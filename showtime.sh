#!/usr/bin/env bash
#
# showtime.sh — 端到端自动化"我借了 X USDC"链上记录
#
# 使用：
#   bash showtime.sh              # 默认 1,000,000 USDC（100 万）
#   bash showtime.sh 10000000     # 1000 万 USDC（多 tx）
#   bash showtime.sh 100000       # 10 万 USDC（最快演示）
#
# 前置：cd contracts && cp .env.example .env && 填好 PRIVATE_KEY 和 SEPOLIA_RPC_URL
#
set -euo pipefail

# ──────────────────────────────────────────────────────────────
# 配置
# ──────────────────────────────────────────────────────────────
TARGET_USDC="${1:-1000000}"          # 想"借"多少 USDC（whole units）
CALLS_PER_TX=100                      # 单 tx 最多 mint 多少次（100 calls = 1M USDC, ~5M gas）
USDC_ADDR="0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8"

# 颜色
B='\033[1m'; G='\033[32m'; Y='\033[33m'; R='\033[31m'; C='\033[36m'; N='\033[0m'

banner() { echo -e "${B}${C}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${N}"; echo -e "${B}${C} $1${N}"; echo -e "${B}${C}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${N}"; }
ok() { echo -e "${G}✓${N} $1"; }
warn() { echo -e "${Y}!${N} $1"; }
fail() { echo -e "${R}✗${N} $1"; exit 1; }

# ──────────────────────────────────────────────────────────────
# 前置检查
# ──────────────────────────────────────────────────────────────
banner "Pre-flight"

[ -f .env ] || fail ".env not found. cp .env.example .env and fill it in."
set -o allexport; source .env; set +o allexport

[ -n "${PRIVATE_KEY:-}" ] || fail "PRIVATE_KEY not set in .env"
[ -n "${SEPOLIA_RPC_URL:-}" ] || fail "SEPOLIA_RPC_URL not set in .env"
command -v forge >/dev/null || fail "forge not installed"
command -v cast >/dev/null || fail "cast not installed"
command -v jq >/dev/null || warn "jq not installed (certificate may be less pretty)"

WALLET=$(cast wallet address --private-key "$PRIVATE_KEY")
ETH_WEI=$(cast balance "$WALLET" --rpc-url sepolia)
ETH_FORMATTED=$(cast --from-wei "$ETH_WEI" 2>/dev/null || echo "$ETH_WEI wei")
ok "Wallet:     $WALLET"
ok "Sepolia ETH: $ETH_FORMATTED"

# 至少需要 ~0.1 ETH 来覆盖部署 + N 次 mint + showtime + cleanup
MIN_WEI="50000000000000000"  # 0.05 ETH
if [ "$(echo "$ETH_WEI < $MIN_WEI" | bc 2>/dev/null || echo 0)" = "1" ]; then
    warn "Wallet ETH < 0.05. Top up at:"
    warn "  https://www.alchemy.com/faucets/ethereum-sepolia"
    warn "  https://faucet.quicknode.com/ethereum/sepolia"
    read -p "Continue anyway? (y/N) " ans
    [ "$ans" = "y" ] || exit 0
fi

# ──────────────────────────────────────────────────────────────
# Phase 1: Deploy contract (or reuse if already)
# ──────────────────────────────────────────────────────────────
banner "Phase 1 — Deploy FlashLoanShowtime"

if [ -n "${FLASH_LOAN_CONTRACT:-}" ] && [ "$FLASH_LOAN_CONTRACT" != "0x________________________________________" ]; then
    # Verify the contract exists on-chain
    CODE=$(cast code "$FLASH_LOAN_CONTRACT" --rpc-url sepolia 2>/dev/null || echo "0x")
    if [ "$CODE" != "0x" ] && [ -n "$CODE" ]; then
        ok "Reusing deployed contract: $FLASH_LOAN_CONTRACT"
    else
        warn "FLASH_LOAN_CONTRACT in .env doesn't exist on-chain. Redeploying."
        FLASH_LOAN_CONTRACT=""
    fi
fi

if [ -z "${FLASH_LOAN_CONTRACT:-}" ] || [ "$FLASH_LOAN_CONTRACT" = "0x________________________________________" ]; then
    forge script script/Deploy.s.sol --rpc-url sepolia --broadcast 2>&1 | tee /tmp/showtime-deploy.log
    FLASH_LOAN_CONTRACT=$(grep -oE '0x[a-fA-F0-9]{40}' /tmp/showtime-deploy.log | tail -1)
    [ -n "$FLASH_LOAN_CONTRACT" ] || fail "Failed to extract contract address"
    ok "Deployed: $FLASH_LOAN_CONTRACT"

    # Persist to .env
    if grep -q "^FLASH_LOAN_CONTRACT=" .env; then
        # macOS sed: -i needs '' for no backup
        sed -i.bak "s|^FLASH_LOAN_CONTRACT=.*|FLASH_LOAN_CONTRACT=$FLASH_LOAN_CONTRACT|" .env && rm .env.bak
    else
        echo "FLASH_LOAN_CONTRACT=$FLASH_LOAN_CONTRACT" >> .env
    fi
    ok "Saved to .env"
fi

# ──────────────────────────────────────────────────────────────
# Phase 2: Load Cannon (mint USDC into contract)
# ──────────────────────────────────────────────────────────────
banner "Phase 2 — Load Cannon (target: $TARGET_USDC USDC)"

# Need enough for: borrow amount + ~1% buffer for fee
BUFFER_USDC=$(( TARGET_USDC / 100 + 10000 ))  # 1% + 10K safety
NEEDED_USDC=$(( TARGET_USDC + BUFFER_USDC ))
NEEDED_CALLS=$(( (NEEDED_USDC + 9999) / 10000 ))  # ceil

# Check current balance to allow re-runs
CURRENT_RAW=$(cast call "$USDC_ADDR" "balanceOf(address)(uint256)" "$FLASH_LOAN_CONTRACT" --rpc-url sepolia | awk '{print $1}')
CURRENT_USDC=$(( CURRENT_RAW / 1000000 ))
ok "Contract currently holds: $CURRENT_USDC USDC"

REMAINING_USDC=$(( NEEDED_USDC > CURRENT_USDC ? NEEDED_USDC - CURRENT_USDC : 0 ))
REMAINING_CALLS=$(( (REMAINING_USDC + 9999) / 10000 ))

if [ "$REMAINING_CALLS" -eq 0 ]; then
    ok "Already have enough USDC. Skipping mint."
else
    NUM_TXS=$(( (REMAINING_CALLS + CALLS_PER_TX - 1) / CALLS_PER_TX ))
    ok "Need $REMAINING_USDC more USDC = $REMAINING_CALLS faucet calls"
    ok "Will split into $NUM_TXS tx(s), $CALLS_PER_TX calls each"

    for i in $(seq 1 "$NUM_TXS"); do
        CHUNK=$CALLS_PER_TX
        if [ "$i" -eq "$NUM_TXS" ]; then
            # Last batch: only mint what's still needed
            DONE_SO_FAR=$(( (i-1) * CALLS_PER_TX ))
            CHUNK=$(( REMAINING_CALLS - DONE_SO_FAR ))
        fi
        warn "Tx $i/$NUM_TXS: minting $((CHUNK * 10000)) USDC..."
        SHOWTIME_LOAD_CALLS=$CHUNK forge script script/LoadCannon.s.sol --rpc-url sepolia --broadcast 2>&1 | tail -5
    done
    ok "Cannon fully loaded."
fi

# ──────────────────────────────────────────────────────────────
# Phase 3: 🎬 SHOWTIME!
# Flashloan amount = min(pool_balance * 0.9, 15000) — 留 10% 安全边际
# ──────────────────────────────────────────────────────────────
banner "Phase 3 — 🎬 SHOWTIME"

# aUSDC 是 Aave V3 储备的实际持有者（Pool 只是路由）
AUSDC_ADDR="0x16dA4541aD1807f4443d92D26044C1147406EB80"
AUSDC_USDC_RAW=$(cast call "$USDC_ADDR" "balanceOf(address)(uint256)" "$AUSDC_ADDR" --rpc-url sepolia | awk '{print $1}')
AUSDC_USDC_WHOLE=$(( AUSDC_USDC_RAW / 1000000 ))
# 用 70% 留安全边际（避免并发借贷导致流动性不足）
SAFE_FLASH_USDC=$(( AUSDC_USDC_WHOLE * 7 / 10 ))
[ "$SAFE_FLASH_USDC" -lt 100 ] && fail "aUSDC 流动性太低：$AUSDC_USDC_WHOLE USDC。换别的 token 或稍后再试。"
ok "aUSDC 实际可借: $AUSDC_USDC_WHOLE USDC  → flashloan: $SAFE_FLASH_USDC USDC"

SHOWTIME_FLASHLOAN_USDC=$SAFE_FLASH_USDC forge script script/Showtime.s.sol --rpc-url sepolia --broadcast 2>&1 | tee /tmp/showtime-fire.log
SHOWTIME_TX=$(grep -oE 'hash:\s*0x[a-fA-F0-9]{64}' /tmp/showtime-fire.log | head -1 | awk '{print $2}')
[ -n "$SHOWTIME_TX" ] || SHOWTIME_TX="(check broadcast logs)"
ok "Showtime tx: $SHOWTIME_TX"

# ──────────────────────────────────────────────────────────────
# Phase 4: Cleanup (optional, recover USDC)
# ──────────────────────────────────────────────────────────────
if [ "${SKIP_CLEANUP:-0}" != "1" ]; then
    banner "Phase 4 — Cleanup"
    forge script script/Cleanup.s.sol --rpc-url sepolia --broadcast 2>&1 | tail -3
fi

# ──────────────────────────────────────────────────────────────
# Phase 5: Generate certificate.md
# ──────────────────────────────────────────────────────────────
banner "Phase 5 — Generate Certificate"

CERT_RAW=$(cast call "$FLASH_LOAN_CONTRACT" "certificate()((uint256,uint256,uint256,uint256,bytes32,address))" --rpc-url sepolia 2>&1)
PEAK_RAW=$(echo "$CERT_RAW" | tr -d '()' | awk -F',' '{print $1}' | tr -d ' ')
PEAK_USDC=$(echo "$CERT_RAW" | tr -d '()' | awk -F',' '{print $2}' | tr -d ' ')
PEAK_BLOCK=$(echo "$CERT_RAW" | tr -d '()' | awk -F',' '{print $3}' | tr -d ' ')
PEAK_TS=$(echo "$CERT_RAW" | tr -d '()' | awk -F',' '{print $4}' | tr -d ' ')
PEAK_HUMAN_TIME=$(date -r "$PEAK_TS" "+%Y-%m-%d %H:%M:%S %Z" 2>/dev/null || echo "(timestamp: $PEAK_TS)")

mkdir -p certificates
CERT_FILE="certificates/$(date +%Y%m%d-%H%M%S)-${PEAK_USDC}-USDC.md"
cat > "$CERT_FILE" <<EOF
# 🏆 Flash Loan Certificate

> 一份永久的链上证明：**你曾经在某一瞬间持有过 ${PEAK_USDC} USDC**。

## 数字

| 字段 | 值 |
|------|-----|
| **峰值持仓** | **${PEAK_USDC} USDC** |
| 原始单位 | ${PEAK_RAW} |
| 区块号 | ${PEAK_BLOCK} |
| 时间戳（UTC） | ${PEAK_HUMAN_TIME} |
| Unix 时间戳 | ${PEAK_TS} |
| 合约地址 | \`${FLASH_LOAN_CONTRACT}\` |
| 你的钱包 | \`${WALLET}\` |

## 链上证据

- **合约**：[sepolia.etherscan.io/address/${FLASH_LOAN_CONTRACT}](https://sepolia.etherscan.io/address/${FLASH_LOAN_CONTRACT})
- **Showtime 交易**：[${SHOWTIME_TX}](https://sepolia.etherscan.io/tx/${SHOWTIME_TX})
- **永久 storage**：调用 \`certificate()\` view 函数随时验证

## 怎么向别人证明？

1. 给他看上面的 Etherscan 链接 — 合约的 \`peakAmount\` storage 永久存着这个数字
2. 让他自己运行：
   \`\`\`bash
   cast call ${FLASH_LOAN_CONTRACT} "certificate()((uint256,uint256,uint256,uint256,bytes32,address))" --rpc-url https://ethereum-sepolia-rpc.publicnode.com
   \`\`\`
3. 链上数据不可篡改 — 只要 Sepolia 还存在，这条记录就在

## 注脚

- 测试网代币没有真实价值（不能兑换法币）
- 但 **"我执行了一笔涉及 ${PEAK_USDC} USDC 的真实区块链交易"** 是 100% 真实的
- 流程：从 Aave Faucet mint 测试 USDC → 供给到 Aave Pool → 闪电贷借出 → 还款 → 取回
EOF

ok "Certificate saved: $CERT_FILE"

# ──────────────────────────────────────────────────────────────
# Final
# ──────────────────────────────────────────────────────────────
banner "🎉 DONE"
echo ""
echo -e "${B}你曾经在区块 ${PEAK_BLOCK} 持有过 ${G}${PEAK_USDC} USDC${N}${B} 整整一个交易内。${N}"
echo ""
echo -e "${C}Etherscan:${N}    https://sepolia.etherscan.io/address/${FLASH_LOAN_CONTRACT}"
echo -e "${C}Showtime TX:${N}  https://sepolia.etherscan.io/tx/${SHOWTIME_TX}"
echo -e "${C}Certificate:${N}  ${CERT_FILE}"
echo ""

# 自动打开浏览器（macOS）
if command -v open >/dev/null; then
    if [ "${NO_OPEN:-0}" != "1" ]; then
        open "https://sepolia.etherscan.io/address/${FLASH_LOAN_CONTRACT}" 2>/dev/null || true
    fi
fi

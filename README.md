# flashloan-showtime

Deploy an Aave V3 flash loan contract on Sepolia, mint test USDC from the faucet, execute a flash loan, and **permanently record your peak holding** on-chain. Costs nothing — testnet ETH and USDC are free.

[中文说明](#中文)

## What it does

Runs a single shell script that:

1. Deploys a `FlashLoanShowtime` contract on Sepolia
2. Loops the Aave faucet to mint test USDC into the contract (10K per call, splits across multiple tx if needed)
3. Triggers a flash loan from Aave V3 — the callback records the contract's peak USDC holding into permanent storage
4. Withdraws remaining USDC back to your wallet
5. Generates a markdown certificate

The on-chain `peakAmount` storage slot is **immutable** unless someone (you) later exceeds it with a higher amount.

## Quick start

```bash
git clone https://github.com/koriyoshi2041/flashloan-showtime
cd flashloan-showtime

forge install foundry-rs/forge-std --no-commit
cp .env.example .env
# edit .env: set PRIVATE_KEY (a fresh test wallet) and SEPOLIA_RPC_URL

bash showtime.sh 100000      # peak ≈ 100K USDC, ~1 minute
bash showtime.sh 1000000     # peak ≈ 1M USDC, ~2 minutes
bash showtime.sh 10000000    # peak ≈ 10M USDC, ~5 minutes
```

The script needs ~0.05 Sepolia ETH for gas. Get it from any faucet:
- https://www.alchemy.com/faucets/ethereum-sepolia
- https://cloud.google.com/application/web3/faucet/ethereum/sepolia
- https://sepolia-faucet.pk910.de/ (no signup, PoW mining)

## How it works

```
┌──────────────────────────────────────────────────────────────┐
│ Phase 1: Deploy FlashLoanShowtime (constructor args: Pool,   │
│          Faucet, USDC — all Aave V3 Sepolia addresses)       │
├──────────────────────────────────────────────────────────────┤
│ Phase 2: loadCannon(N) — loops `faucet.mint(USDC, self, 10K)`│
│          N times. For 1M USDC target: N=100, ~5M gas, 1 tx   │
├──────────────────────────────────────────────────────────────┤
│ Phase 3: executeShowtime(amount) — calls Aave's              │
│          flashLoanSimple. In the callback, contract briefly  │
│          holds (minted_balance + flashloan_amount) USDC      │
│          and writes peakAmount/peakBlock/peakTimestamp to    │
│          permanent storage                                   │
├──────────────────────────────────────────────────────────────┤
│ Phase 4: Cleanup — transfer remaining USDC back to owner     │
├──────────────────────────────────────────────────────────────┤
│ Phase 5: Generate certificate.md with Etherscan links        │
└──────────────────────────────────────────────────────────────┘
```

## Verify the certificate

Anyone can verify the on-chain proof:

```bash
cast call <your-contract> \
  "certificate()((uint256,uint256,uint256,uint256,bytes32,address))" \
  --rpc-url https://ethereum-sepolia-rpc.publicnode.com
```

Returns `(peakAmount, peakAmountInUSDC, peakBlock, peakTimestamp, txOriginHash, contractAddress)`.

## Repository layout

```
.
├── showtime.sh                 Entry point — orchestrates all phases
├── foundry.toml                Foundry project config
├── .env.example                Template for PRIVATE_KEY / SEPOLIA_RPC_URL
├── src/
│   ├── FlashLoanShowtime.sol   Main contract with peak storage
│   └── FlashLoanZeroCost.sol   Minimal flash loan example for learning
├── script/
│   ├── Deploy.s.sol            Deploy FlashLoanShowtime
│   ├── LoadCannon.s.sol        Batch mint USDC from faucet
│   ├── Showtime.s.sol          Trigger the flash loan
│   ├── Cleanup.s.sol           Sweep USDC back to owner
│   └── RunFlashLoan.s.sol      Run the minimal example
└── test/
    └── FlashLoanZeroCost.t.sol Fork tests for the minimal example
```

## Addresses used (Aave V3 Sepolia)

| Contract | Address |
|----------|---------|
| Pool | `0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951` |
| Faucet | `0xC959483DBa39aa9E78757139af0e9a2EDEb3f42D` |
| USDC | `0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8` |

## Security

- ⚠️ Use a **dedicated burn wallet** for `.env`. Never use your main wallet's private key.
- The contract has no upgrade mechanism, no selfdestruct, and no admin function to overwrite peak data. The `peakAmount` slot can only be replaced by a strictly larger value.
- Sepolia testnet tokens have no real-world value. Don't deposit real funds to any address used here.

## License

MIT

---

## 中文

在 Sepolia 测试网部署 Aave V3 闪电贷合约，从 faucet 铸测试 USDC，执行闪电贷，把**峰值持仓永久写入链上 storage**。全程 $0 — Sepolia 的 ETH 和测试 USDC 都免费。

### 它做什么

跑一个 shell 脚本：

1. 部署 `FlashLoanShowtime` 合约到 Sepolia
2. 循环调 Aave Faucet 给合约铸测试 USDC（每次最多 10K，多 tx 自动分批）
3. 触发 Aave V3 闪电贷 — callback 把合约峰值持仓写入合约 storage
4. 把剩余 USDC 转回钱包
5. 生成 markdown 证书

链上 `peakAmount` storage slot 不可篡改（除非你之后用更高金额覆盖）。

### 快速开始

```bash
git clone https://github.com/koriyoshi2041/flashloan-showtime
cd flashloan-showtime

forge install foundry-rs/forge-std --no-commit
cp .env.example .env
# 编辑 .env：填 PRIVATE_KEY（新的测试钱包）和 SEPOLIA_RPC_URL

bash showtime.sh 100000      # 峰值约 10万 USDC，1 分钟
bash showtime.sh 1000000     # 峰值约 100万 USDC，2 分钟
bash showtime.sh 10000000    # 峰值约 1000万 USDC，5 分钟
```

需要 ~0.05 Sepolia ETH 当 gas，从 faucet 免费领。

### 验证证书

任何人都能验证链上证据：

```bash
cast call <your-contract> \
  "certificate()((uint256,uint256,uint256,uint256,bytes32,address))" \
  --rpc-url https://ethereum-sepolia-rpc.publicnode.com
```

### 安全

- ⚠️ `.env` 里**必须**用专用测试钱包，不要用你的主钱包私钥
- 合约没有升级机制、没有 selfdestruct、没有管理员可以覆盖峰值。`peakAmount` 只能被**严格更大**的金额覆盖
- 测试网代币没有实际价值，不要往这里转任何真钱

### License

MIT

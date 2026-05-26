// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title FlashLoanShowtime — "我曾经持有过 1000 万美元" 的链上证书
/// @notice 自动化流程：
///   1) 从 Aave Sepolia Faucet 批量 mint USDC 注入合约
///   2) 把 USDC 供给（supply）Aave Pool（让 pool 有足够流动性）
///   3) 触发闪电贷借走它（在 callback 内记录"峰值持仓"到链上永久 storage）
///   4) 还款 + 取回 supply
/// @dev 所有数据（peakAmount, peakBlock, peakTimestamp）永久写入合约 storage —
///      未来任何时候任何人都能通过 sepolia.etherscan.io 看到证据。

interface IERC20 {
    function approve(address spender, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
}

interface IFaucet {
    function mint(address token, address to, uint256 amount) external returns (uint256);
    function MAX_MINT_AMOUNT() external view returns (uint256);
}

interface IPool {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 referralCode) external;
    function withdraw(address asset, uint256 amount, address to) external returns (uint256);
    function flashLoanSimple(
        address receiverAddress,
        address asset,
        uint256 amount,
        bytes calldata params,
        uint16 referralCode
    ) external;
}

interface IFlashLoanSimpleReceiver {
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata params
    ) external returns (bool);
}

contract FlashLoanShowtime is IFlashLoanSimpleReceiver {
    // ────────── Constants ──────────
    IPool public immutable POOL;
    IFaucet public immutable FAUCET;
    address public immutable USDC;
    address public immutable OWNER;

    // ────────── Permanent on-chain proof of "I held this much money" ──────────
    uint256 public peakAmount;       // 最高持仓量（原始单位）
    uint256 public peakBlock;        // 在哪个区块达到的
    uint256 public peakTimestamp;    // 时间戳（unix）
    bytes32 public peakTxOrigin;     // 触发的钱包（hash 形式，存储节省）

    // ────────── Events ──────────
    event CannonLoaded(uint256 totalMinted, uint256 calls);
    event SupplyToPool(uint256 amount);
    event Showtime(uint256 borrowAmount, uint256 blockNumber, uint256 timestamp);
    event PeakReached(uint256 amount, uint256 blockNumber, uint256 timestamp);
    event LoanRepaid(uint256 totalRepaid);
    event SupplyWithdrawn(uint256 amount);

    error OnlyOwner();
    error OnlyPool();
    error UntrustedInitiator();
    error InsufficientBalance();

    constructor(address _pool, address _faucet, address _usdc) {
        POOL = IPool(_pool);
        FAUCET = IFaucet(_faucet);
        USDC = _usdc;
        OWNER = msg.sender;
    }

    // ════════════════════════════════════════════════════════════════════
    // PHASE 1: LOAD THE CANNON
    // 从 faucet 循环 mint USDC 到合约。每次 mint 上限由 faucet 控制（10K USDC）。
    // 单笔 tx 的 gas 限制了能 mint 多少次（~600-1000 次内安全）。
    // ════════════════════════════════════════════════════════════════════

    /// @notice 单笔 tx 内循环 mint。numCalls 决定本次 tx 拉多少 USDC。
    /// @param numCalls 调用 faucet 的次数。每次 mint MAX_MINT_AMOUNT USDC（=10000 USDC）。
    function loadCannon(uint256 numCalls) external {
        if (msg.sender != OWNER) revert OnlyOwner();

        uint256 maxAmount = FAUCET.MAX_MINT_AMOUNT() * 10 ** 6; // 10000 * 1e6 = 1e10
        for (uint256 i = 0; i < numCalls; i++) {
            FAUCET.mint(USDC, address(this), maxAmount);
        }

        emit CannonLoaded(numCalls * maxAmount, numCalls);
    }

    // ════════════════════════════════════════════════════════════════════
    // PHASE 2 & 3: SHOWTIME!
    // 供给 USDC 到 pool → 触发闪电贷 → 记录峰值 → 还款 → 取回供给
    // ════════════════════════════════════════════════════════════════════

    /// @notice 启动 SHOWTIME。从 Aave Pool 现有储备 flashloan，无需 supply（绕开 cap 限制）。
    ///         峰值持仓 = 合约当前余额（来自 mint）+ flashloan 金额。
    /// @param flashLoanAmount 从 pool 借多少 USDC（必须 ≤ pool 当前 USDC 储备）。
    function executeShowtime(uint256 flashLoanAmount) external {
        if (msg.sender != OWNER) revert OnlyOwner();

        uint256 balance = IERC20(USDC).balanceOf(address(this));
        // 只需要 fee buffer（0.05%）— 合约里的 mint 余额会构成峰值的主体
        uint256 feeNeeded = (flashLoanAmount * 5) / 10000 + 1;
        if (balance < feeNeeded) revert InsufficientBalance();

        emit Showtime(flashLoanAmount, block.number, block.timestamp);
        POOL.flashLoanSimple(address(this), USDC, flashLoanAmount, "", 0);
    }

    /// @notice Aave callback。此刻合约持有 `amount` USDC（刚到账）。
    /// @dev 我们用这个瞬间记录"峰值持仓"到永久 storage。
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata /* params */
    ) external override returns (bool) {
        if (msg.sender != address(POOL)) revert OnlyPool();
        if (initiator != address(this)) revert UntrustedInitiator();
        if (asset != USDC) return false;

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 🎬 THIS IS THE MOMENT.
        // 此刻合约持有 (amount + 之前供给后剩余的少量) USDC。
        // 记录到永久 storage —— 任何人未来都能从链上读到。
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        uint256 currentHolding = IERC20(USDC).balanceOf(address(this));
        if (currentHolding > peakAmount) {
            peakAmount = currentHolding;
            peakBlock = block.number;
            peakTimestamp = block.timestamp;
            peakTxOrigin = keccak256(abi.encodePacked(tx.origin));
            emit PeakReached(currentHolding, block.number, block.timestamp);
        }

        // 还款：approve pool 取走 amount + premium
        uint256 totalRepay = amount + premium;
        IERC20(asset).approve(address(POOL), totalRepay);
        emit LoanRepaid(totalRepay);
        return true;
    }

    // ════════════════════════════════════════════════════════════════════
    // VIEW: CERTIFICATE
    // 任何人随时可以调用这个函数读取链上证书。
    // ════════════════════════════════════════════════════════════════════

    struct Certificate {
        uint256 peakAmount;
        uint256 peakAmountHumanReadable; // 除以 10^6 后的整数（USDC 简单视图）
        uint256 peakBlock;
        uint256 peakTimestamp;
        bytes32 peakTxOriginHash;
        address contractAddress;
    }

    function certificate() external view returns (Certificate memory) {
        return Certificate({
            peakAmount: peakAmount,
            peakAmountHumanReadable: peakAmount / 10 ** 6,
            peakBlock: peakBlock,
            peakTimestamp: peakTimestamp,
            peakTxOriginHash: peakTxOrigin,
            contractAddress: address(this)
        });
    }

    // ════════════════════════════════════════════════════════════════════
    // RESCUE: 把剩余 token 转回 owner
    // ════════════════════════════════════════════════════════════════════

    function rescue(address token) external {
        if (msg.sender != OWNER) revert OnlyOwner();
        uint256 bal = IERC20(token).balanceOf(address(this));
        if (bal > 0) {
            bool ok = IERC20(token).transfer(OWNER, bal);
            require(ok, "transfer failed");
        }
    }
}

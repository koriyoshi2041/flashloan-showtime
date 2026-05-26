// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title FlashLoanZeroCost
/// @notice 一个最小化、教育用途的 Aave V3 闪电贷接收合约。
///         展示闪电贷的核心机制：借 → 在 callback 内做事 → 还。
///         我们这里"做事"只是发个事件——证明流程跑通。
/// @dev Aave V3 收费 0.05%。所以触发前合约里必须有至少 `amount * 0.0005` 的 token。

interface IERC20 {
    function approve(address spender, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
}

interface IPool {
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

contract FlashLoanZeroCost is IFlashLoanSimpleReceiver {
    IPool public immutable POOL;
    address public immutable OWNER;

    event FlashLoanTriggered(address indexed asset, uint256 amount);
    event FlashLoanReceived(address indexed asset, uint256 amount, uint256 premium);
    event FlashLoanRepaid(address indexed asset, uint256 totalRepaid);
    event Rescued(address indexed token, uint256 amount);

    error OnlyOwner();
    error OnlyPool();
    error UntrustedInitiator();

    constructor(address _pool) {
        POOL = IPool(_pool);
        OWNER = msg.sender;
    }

    /// @notice 启动闪电贷。
    /// @param asset    要借的 ERC20（例如 Sepolia USDC）
    /// @param amount   借多少（原始单位，例如 1000 USDC = 1000 * 10**6）
    function trigger(address asset, uint256 amount) external {
        if (msg.sender != OWNER) revert OnlyOwner();
        emit FlashLoanTriggered(asset, amount);
        POOL.flashLoanSimple(address(this), asset, amount, "", 0);
    }

    /// @notice Aave 在借给我们 token 后会回调这里。
    /// @dev 我们的"工作"就是：什么都不做，然后归还。
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata /* params */
    ) external override returns (bool) {
        if (msg.sender != address(POOL)) revert OnlyPool();
        if (initiator != address(this)) revert UntrustedInitiator();

        emit FlashLoanReceived(asset, amount, premium);

        // 🚀 此处可以做任何事：
        //   - swap 套利
        //   - 清算
        //   - 抵押品互换
        //   - 协议操纵（请不要）
        //   - 什么都不做（本合约）

        uint256 totalRepay = amount + premium;
        IERC20(asset).approve(address(POOL), totalRepay);
        emit FlashLoanRepaid(asset, totalRepay);
        return true;
    }

    /// @notice 把合约里剩余的 token 提回 owner（例如未用完的 premium 余量）。
    function rescue(address token) external {
        if (msg.sender != OWNER) revert OnlyOwner();
        uint256 bal = IERC20(token).balanceOf(address(this));
        if (bal > 0) {
            bool ok = IERC20(token).transfer(OWNER, bal);
            require(ok, "transfer failed");
            emit Rescued(token, bal);
        }
    }
}

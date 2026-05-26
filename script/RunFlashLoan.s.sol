// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {FlashLoanZeroCost} from "../src/FlashLoanZeroCost.sol";

/// @notice 触发一次闪电贷。
/// 前置条件：
///   - 已部署 FlashLoanZeroCost（FLASH_LOAN_CONTRACT 设在 .env）
///   - 合约里有至少 1 USDC（覆盖 0.05% 手续费）
/// 使用：
///   forge script script/RunFlashLoan.s.sol --rpc-url sepolia --broadcast
contract RunFlashLoan is Script {
    // Sepolia test USDC (6 decimals)
    address constant USDC_SEPOLIA = 0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8;

    // 默认借 1000 USDC（够展示，又不至于借大到 Sepolia 池子流动性不足）
    uint256 constant FLASH_LOAN_AMOUNT = 1_000 * 10 ** 6;

    function run() external {
        address flashLoanContract = vm.envAddress("FLASH_LOAN_CONTRACT");
        uint256 pk = vm.envUint("PRIVATE_KEY");

        console.log("Triggering flash loan...");
        console.log("Contract:", flashLoanContract);
        console.log("Asset (USDC):", USDC_SEPOLIA);
        console.log("Amount:", FLASH_LOAN_AMOUNT, "(1000 USDC, 6 decimals)");

        vm.startBroadcast(pk);
        FlashLoanZeroCost(flashLoanContract).trigger(USDC_SEPOLIA, FLASH_LOAN_AMOUNT);
        vm.stopBroadcast();

        console.log("Flash loan complete. Check sepolia.etherscan.io for the tx.");
    }
}

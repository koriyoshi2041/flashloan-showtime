// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {FlashLoanShowtime} from "../src/FlashLoanShowtime.sol";

interface IERC20View {
    function balanceOf(address) external view returns (uint256);
}

/// @notice 把合约里剩余的 USDC 转回 owner 钱包。
/// 使用：
///   forge script script/Cleanup.s.sol --rpc-url sepolia --broadcast
contract Cleanup is Script {
    address constant USDC = 0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8;

    function run() external {
        address ftc = vm.envAddress("FLASH_LOAN_CONTRACT");
        uint256 before = IERC20View(USDC).balanceOf(ftc);
        console.log("Contract USDC balance before:", before);

        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        FlashLoanShowtime(ftc).rescue(USDC);
        vm.stopBroadcast();

        console.log("Cleanup complete.");
    }
}

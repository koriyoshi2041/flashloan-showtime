// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {FlashLoanShowtime} from "../src/FlashLoanShowtime.sol";

/// @notice 部署 FlashLoanShowtime 到 Sepolia
/// 使用：
///   forge script script/Deploy.s.sol --rpc-url sepolia --broadcast
contract Deploy is Script {
    address constant AAVE_POOL_SEPOLIA = 0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951;
    address constant AAVE_FAUCET_SEPOLIA = 0xC959483DBa39aa9E78757139af0e9a2EDEb3f42D;
    address constant USDC_SEPOLIA = 0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8;

    function run() external returns (FlashLoanShowtime showtime) {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        showtime = new FlashLoanShowtime(AAVE_POOL_SEPOLIA, AAVE_FAUCET_SEPOLIA, USDC_SEPOLIA);
        vm.stopBroadcast();

        console.log("==============================================");
        console.log("FlashLoanShowtime deployed at:");
        console.logAddress(address(showtime));
        console.log("==============================================");
        console.log("");
        console.log("Next: set FLASH_LOAN_CONTRACT in .env, then run:");
        console.log("  forge script script/LoadCannon.s.sol --rpc-url sepolia --broadcast");
    }
}

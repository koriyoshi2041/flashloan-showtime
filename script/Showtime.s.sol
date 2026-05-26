// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {FlashLoanShowtime} from "../src/FlashLoanShowtime.sol";

interface IERC20View {
    function balanceOf(address) external view returns (uint256);
}

/// @notice 🎬 触发闪电贷。
///         "节目效果"来自合约里 mint 的余额 + flashloan 金额构成的峰值持仓，
///         峰值会被永久写入合约 storage。
/// 使用：
///   SHOWTIME_FLASHLOAN_USDC=10000 forge script script/Showtime.s.sol --rpc-url sepolia --broadcast
///   (默认 SHOWTIME_FLASHLOAN_USDC=10000，对应 10000 USDC flashloan)
///
/// 注意：Aave Sepolia USDC 池子流动性约 20K USDC，flashloan 金额必须 < pool 余额。
contract Showtime is Script {
    address constant USDC = 0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8;
    address constant POOL = 0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951;

    function run() external {
        address ftc = vm.envAddress("FLASH_LOAN_CONTRACT");
        uint256 flashWhole = vm.envOr("SHOWTIME_FLASHLOAN_USDC", uint256(10_000));
        uint256 flashAmount = flashWhole * 10 ** 6;

        uint256 contractBalance = IERC20View(USDC).balanceOf(ftc);
        uint256 poolBalance = IERC20View(USDC).balanceOf(POOL);
        uint256 expectedPeak = contractBalance + flashAmount;

        console.log("==============================================");
        console.log("Pre-flight checks:");
        console.log("  Contract:", ftc);
        console.log("  Contract USDC balance (whole):", contractBalance / 10 ** 6);
        console.log("  Pool USDC balance (whole):    ", poolBalance / 10 ** 6);
        console.log("  Flash loan amount (whole):    ", flashWhole);
        console.log("  Expected PEAK (whole):        ", expectedPeak / 10 ** 6);
        console.log("==============================================");

        require(flashAmount <= poolBalance, "Flash loan exceeds pool liquidity");
        require(contractBalance >= (flashAmount * 5) / 10000 + 1, "Insufficient USDC for fee");

        console.log("");
        console.log("3...");
        console.log("2...");
        console.log("1...");
        console.log("SHOWTIME!");
        console.log("");

        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        FlashLoanShowtime(ftc).executeShowtime(flashAmount);
        vm.stopBroadcast();

        FlashLoanShowtime.Certificate memory cert = FlashLoanShowtime(ftc).certificate();
        console.log("==============================================");
        console.log("CERTIFICATE (permanent on-chain proof):");
        console.log("  Peak holding (raw):   ", cert.peakAmount);
        console.log("  Peak holding (USDC):  ", cert.peakAmountHumanReadable);
        console.log("  Peak block:           ", cert.peakBlock);
        console.log("  Peak timestamp:       ", cert.peakTimestamp);
        console.log("==============================================");
        console.log("");
        console.log("View on Etherscan:");
        console.log("https://sepolia.etherscan.io/address/");
        console.logAddress(ftc);
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {FlashLoanShowtime} from "../src/FlashLoanShowtime.sol";

/// @notice 单次 tx 内循环调用 faucet，往合约里"装炮弹"。
///         每个 call 铸 10000 USDC，所以 numCalls=200 铸 2M USDC。
/// 使用：
///   SHOWTIME_LOAD_CALLS=100 forge script script/LoadCannon.s.sol --rpc-url sepolia --broadcast
///   (默认 100 = 1M USDC，单 tx 安全)
///
/// 想要 10M USDC？运行 5 次，每次 numCalls=200：
///   for i in 1 2 3 4 5; do SHOWTIME_LOAD_CALLS=200 forge script script/LoadCannon.s.sol --rpc-url sepolia --broadcast; done
contract LoadCannon is Script {
    function run() external {
        address ftc = vm.envAddress("FLASH_LOAN_CONTRACT");
        uint256 numCalls = vm.envOr("SHOWTIME_LOAD_CALLS", uint256(100));
        require(numCalls > 0 && numCalls <= 600, "numCalls must be in (0, 600]");

        uint256 expectedMint = numCalls * 10_000;
        console.log("LoadCannon: calling faucet", numCalls, "times");
        console.log("Will mint USDC (whole units):", expectedMint);

        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        FlashLoanShowtime(ftc).loadCannon(numCalls);
        vm.stopBroadcast();

        console.log("Cannon loaded.");
    }
}

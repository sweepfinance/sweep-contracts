// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Script, console} from "forge-std/Script.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {SweepToken} from "../src/SweepToken.sol";
import {SweepLedger} from "../src/SweepLedger.sol";

/// @notice Deploys the full set: TimelockController (Safe proposes/executes, no admin), SweepToken and SweepLedger.
///         The Safe is the guardian of both contracts and receives the whole supply.
///   forge script script/Deploy.s.sol --rpc-url bsc_testnet --broadcast --verify --account <keystore>
contract Deploy is Script {
    function run() external returns (TimelockController timelock, SweepToken token, SweepLedger ledger) {
        address safe = vm.envAddress("SAFE_ADDRESS");
        address relayer = vm.envAddress("RELAYER_ADDRESS");
        uint256 delay = vm.envUint("TIMELOCK_DELAY_SEC");
        uint256 burnCap = vm.envUint("BURN_CAP_PER_HOUR");

        address[] memory roles = new address[](1);
        roles[0] = safe;

        vm.startBroadcast();
        timelock = new TimelockController(delay, roles, roles, address(0));
        token = new SweepToken(safe, address(timelock), safe);
        ledger = new SweepLedger(token, address(timelock), safe, relayer, burnCap);
        vm.stopBroadcast();

        console.log("TimelockController", address(timelock));
        console.log("SweepToken", address(token));
        console.log("SweepLedger", address(ledger));
    }
}

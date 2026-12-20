// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Script, console} from "forge-std/Script.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {SweepToken} from "../src/SweepToken.sol";
import {SweepLedger} from "../src/SweepLedger.sol";

/// @notice Local development deploy against anvil (chain id 97). Same set as `Deploy.s.sol`, with a 60 second timelock,
///         then the Safe stand-in funds the Users and Game vaults so the backend relayer can start moving right away.
///   pnpm deploy:local
/// @dev Uses anvil's default accounts (mnemonic "test test ... junk"): #0 deployer, #1 Safe, #2 relayer. Their keys
///      are public test keys; never use them, or this script, on a real network.
contract DeployLocal is Script {
    /// @dev anvil account #1, stands in for the Safe.
    uint256 internal constant SAFE_KEY = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    /// @dev anvil account #2, the backend relayer (RELAYER_PRIVATE_KEY in the backend .env).
    address internal constant RELAYER = 0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC;

    uint256 internal constant TIMELOCK_DELAY = 60;
    uint256 internal constant BURN_CAP_PER_HOUR = 1_000e18;
    uint256 internal constant USERS_DEPOSIT = 1_000_000e18;
    uint256 internal constant GAME_DEPOSIT = 1_000_000e18;

    function run() external returns (TimelockController timelock, SweepToken token, SweepLedger ledger) {
        require(block.chainid == 97, "DeployLocal: anvil --chain-id 97 only");
        address safe = vm.addr(SAFE_KEY);

        address[] memory roles = new address[](1);
        roles[0] = safe;

        vm.startBroadcast();
        timelock = new TimelockController(TIMELOCK_DELAY, roles, roles, address(0));
        token = new SweepToken(safe, address(timelock), safe);
        ledger = new SweepLedger(token, address(timelock), safe, RELAYER, BURN_CAP_PER_HOUR);
        vm.stopBroadcast();

        vm.startBroadcast(SAFE_KEY);
        token.approve(address(ledger), USERS_DEPOSIT + GAME_DEPOSIT);
        ledger.deposit(SweepLedger.Vault.Users, USERS_DEPOSIT);
        ledger.deposit(SweepLedger.Vault.Game, GAME_DEPOSIT);
        vm.stopBroadcast();

        console.log("TimelockController", address(timelock));
        console.log("Safe (anvil #1)", safe);
        console.log("");
        console.log("# backend .env");
        console.log("CHAIN_RPC_URL=http://localhost:8545");
        console.log("CHAIN_ID=97");
        console.log(string.concat("SWEEP_TOKEN_ADDRESS=", vm.toString(address(token))));
        console.log(string.concat("SWEEP_LEDGER_ADDRESS=", vm.toString(address(ledger))));
        console.log("RELAYER_PRIVATE_KEY=0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a");
    }
}

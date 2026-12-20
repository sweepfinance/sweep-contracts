// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SweepToken} from "../../src/SweepToken.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";

/// @dev Production role setup: Safe = guardian (no delay), TimelockController (48h, Safe proposes/executes) = owner.
contract RolesTest is Test {
    uint256 internal _refs;

    function _ref() internal returns (bytes32) {
        return bytes32(++_refs);
    }

    uint256 internal constant DELAY = 48 hours;

    TimelockController internal timelock;
    SweepToken internal token;
    SweepLedger internal ledger;

    address internal safe = makeAddr("safe");
    address internal relayer = makeAddr("relayer");
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        address[] memory roles = new address[](1);
        roles[0] = safe;
        timelock = new TimelockController(DELAY, roles, roles, address(0));
        token = new SweepToken(safe, address(timelock), safe);
        ledger = new SweepLedger(token, address(timelock), safe, relayer, type(uint256).max);

        vm.startPrank(safe);
        token.approve(address(ledger), 1_000e18);
        ledger.deposit(SweepLedger.Vault.Game, 1_000e18);
        vm.stopPrank();
    }

    function _schedule(address target, bytes memory data) internal returns (bytes32 salt) {
        salt = keccak256(data);
        vm.prank(safe);
        timelock.schedule(target, 0, data, bytes32(0), salt, DELAY);
    }

    function _execute(address target, bytes memory data, bytes32 salt) internal {
        vm.prank(safe);
        timelock.execute(target, 0, data, bytes32(0), salt);
    }

    // ---------------------------------------------------------------- guardian: immediate

    function test_guardianDepositsAndPausesImmediately() public {
        vm.startPrank(safe);
        ledger.pauseVault(SweepLedger.Vault.Game);
        token.pause();
        vm.stopPrank();
        assertTrue(ledger.isPaused(SweepLedger.Vault.Game));
        assertTrue(token.paused());
    }

    function test_guardianCannotUseOwnerFunctions() public {
        vm.startPrank(safe);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, safe));
        ledger.withdraw(SweepLedger.Vault.Game, safe, 1);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, safe));
        ledger.unpauseVault(SweepLedger.Vault.Game);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, safe));
        ledger.setRelayer(attacker);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, safe));
        token.unpause();
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, safe));
        token.setBlacklisted(attacker, true);
        vm.stopPrank();
    }

    function test_othersCannotPause() public {
        vm.expectRevert(SweepLedger.NotGuardianOrOwner.selector);
        vm.prank(relayer);
        ledger.pauseVault(SweepLedger.Vault.Users);
        vm.expectRevert(SweepToken.NotGuardianOrOwner.selector);
        vm.prank(attacker);
        token.pause();
    }

    // ---------------------------------------------------------------- owner: 48h timelock

    function test_withdrawNeedsTimelockDelay() public {
        bytes memory data = abi.encodeCall(SweepLedger.withdraw, (SweepLedger.Vault.Game, safe, 100e18));
        bytes32 salt = _schedule(address(ledger), data);

        // Too early.
        vm.warp(block.timestamp + DELAY - 1);
        vm.expectRevert();
        _execute(address(ledger), data, salt);

        vm.warp(block.timestamp + 1);
        uint256 before = token.balanceOf(safe);
        _execute(address(ledger), data, salt);
        assertEq(token.balanceOf(safe), before + 100e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Game), 900e18);
    }

    function test_incidentFlow_pauseNowRotateRelayerAfterDelay() public {
        // Relayer key leaked: the Safe stops every vault right away...
        vm.startPrank(safe);
        for (uint8 b; b < 5; ++b) {
            ledger.pauseVault(SweepLedger.Vault(b));
        }
        vm.stopPrank();

        // ...and the leaked key can move nothing.
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](1);
        moves[0] = SweepLedger.Move({
            from: SweepLedger.Vault.Game, to: SweepLedger.Target.Users, amount: 1e18, kind: 0, ref: _ref(), data: ""
        });
        vm.expectRevert(abi.encodeWithSelector(SweepLedger.VaultIsPaused.selector, SweepLedger.Vault.Game));
        vm.prank(relayer);
        ledger.moveBatch(1, moves);

        // New relayer and unpause go through the timelock.
        address next = makeAddr("relayer2");
        bytes memory setRelayer = abi.encodeCall(SweepLedger.setRelayer, (next));
        bytes memory unpause = abi.encodeCall(SweepLedger.unpauseVault, (SweepLedger.Vault.Game));
        bytes32 s1 = _schedule(address(ledger), setRelayer);
        bytes32 s2 = _schedule(address(ledger), unpause);
        vm.warp(block.timestamp + DELAY);
        _execute(address(ledger), setRelayer, s1);
        _execute(address(ledger), unpause, s2);

        vm.prank(next);
        ledger.moveBatch(1, moves);
        assertEq(ledger.relayer(), next);
    }

    function test_attackerCannotSchedule() public {
        bytes memory data = abi.encodeCall(SweepLedger.withdraw, (SweepLedger.Vault.Game, attacker, 1));
        vm.expectRevert();
        vm.prank(attacker);
        timelock.schedule(address(ledger), 0, data, bytes32(0), bytes32(0), DELAY);
    }
}

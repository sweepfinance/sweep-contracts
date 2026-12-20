// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {SweepToken} from "../../src/SweepToken.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";

contract SweepTokenTest is Test {
    uint256 internal _refs;

    function _ref() internal returns (bytes32) {
        return bytes32(++_refs);
    }

    SweepToken internal token;
    address internal safe = makeAddr("safe");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public {
        token = new SweepToken(safe, safe, safe);
        vm.prank(safe);
        assertTrue(token.transfer(alice, 1_000e18));
    }

    // ---------------------------------------------------------------- basics

    function test_metadata() public view {
        assertEq(keccak256(bytes(token.name())), keccak256("SWEEP"));
        assertEq(keccak256(bytes(token.symbol())), keccak256("SWEEP"));
        assertEq(uint256(token.decimals()), 18);
        assertEq(token.owner(), safe);
    }

    function test_fixedSupplyToTreasury() public view {
        assertEq(token.totalSupply(), 999_666_333e18);
        assertEq(token.balanceOf(safe) + token.balanceOf(alice), 999_666_333e18);
    }

    function test_rejectsZeroTreasury() public {
        vm.expectRevert(SweepToken.ZeroAddress.selector);
        new SweepToken(address(0), safe, safe);
    }

    function test_rejectsZeroOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new SweepToken(safe, address(0), safe);
    }

    function test_burnReducesSupply() public {
        vm.prank(alice);
        token.burn(100e18);
        assertEq(token.totalSupply(), 999_666_233e18);
    }

    function test_burnFrom() public {
        vm.prank(alice);
        token.approve(bob, 10e18);
        vm.prank(bob);
        token.burnFrom(alice, 10e18);
        assertEq(token.balanceOf(alice), 990e18);
    }

    function testFuzz_transferNoTax(uint256 amount) public {
        amount = bound(amount, 0, token.balanceOf(alice));
        vm.prank(alice);
        assertTrue(token.transfer(bob, amount));
        assertEq(token.balanceOf(bob), amount);
        assertEq(token.totalSupply(), 999_666_333e18);
    }

    // ---------------------------------------------------------------- pause

    function test_pauseStopsTransfersAndBurns() public {
        vm.prank(safe);
        token.pause();

        vm.startPrank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transfer(bob, 1e18);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        token.burn(1e18);
        vm.stopPrank();

        vm.prank(safe);
        token.unpause();
        vm.prank(alice);
        assertTrue(token.transfer(bob, 1e18));
    }

    function test_pauseOnlyOwner() public {
        vm.expectRevert(SweepToken.NotGuardianOrOwner.selector);
        vm.prank(alice);
        token.pause();
    }

    // ---------------------------------------------------------------- blacklist

    function test_blacklistBlocksSendReceiveBurn() public {
        vm.prank(safe);
        token.setBlacklisted(alice, true);
        assertTrue(token.isBlacklisted(alice));

        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(SweepToken.Blacklisted.selector, alice));
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transfer(bob, 1e18);
        vm.expectRevert(abi.encodeWithSelector(SweepToken.Blacklisted.selector, alice));
        token.burn(1e18);
        vm.stopPrank();

        vm.expectRevert(abi.encodeWithSelector(SweepToken.Blacklisted.selector, alice));
        vm.prank(safe);
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transfer(alice, 1e18);

        vm.prank(safe);
        token.setBlacklisted(alice, false);
        vm.prank(alice);
        assertTrue(token.transfer(bob, 1e18));
    }

    function test_blacklistedSpenderCannotTransferFrom() public {
        vm.prank(alice);
        token.approve(bob, 10e18);
        vm.prank(safe);
        token.setBlacklisted(bob, true);

        vm.expectRevert(abi.encodeWithSelector(SweepToken.Blacklisted.selector, bob));
        vm.prank(bob);
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transferFrom(alice, safe, 10e18);
    }

    function test_blacklistGuards() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        token.setBlacklisted(bob, true);

        vm.expectRevert(SweepToken.ZeroAddress.selector);
        vm.prank(safe);
        token.setBlacklisted(address(0), true);
    }

    // ---------------------------------------------------------------- guardian

    function test_rejectsZeroGuardian() public {
        vm.expectRevert(SweepToken.ZeroAddress.selector);
        new SweepToken(safe, safe, address(0));
    }

    function test_setGuardian() public {
        address next = makeAddr("guardian2");
        vm.expectEmit(true, true, false, false, address(token));
        emit SweepToken.GuardianChanged(safe, next);
        vm.prank(safe);
        token.setGuardian(next);
        assertEq(token.guardian(), next);

        // The new guardian can pause but cannot unpause.
        vm.prank(next);
        token.pause();
        assertTrue(token.paused());
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, next));
        vm.prank(next);
        token.unpause();
    }

    function test_setGuardianGuards() public {
        vm.expectRevert(SweepToken.ZeroAddress.selector);
        vm.prank(safe);
        token.setGuardian(address(0));

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vm.prank(alice);
        token.setGuardian(alice);
    }

    function test_ownershipTwoStep() public {
        address newSafe = makeAddr("newSafe");
        vm.prank(safe);
        token.transferOwnership(newSafe);
        assertEq(token.owner(), safe);
        vm.prank(newSafe);
        token.acceptOwnership();
        assertEq(token.owner(), newSafe);
    }

    function test_renounceClearsGuardian() public {
        vm.prank(safe);
        token.renounceOwnership();
        assertEq(token.owner(), address(0));
        assertEq(token.guardian(), address(0));

        // The old guardian can no longer pause, so there is no pause nobody could lift.
        vm.expectRevert(SweepToken.NotGuardianOrOwner.selector);
        vm.prank(safe);
        token.pause();
    }

    function test_renounceRevertsWhilePaused() public {
        vm.startPrank(safe);
        token.pause();
        vm.expectRevert(SweepToken.RenounceWhilePaused.selector);
        token.renounceOwnership();
        vm.stopPrank();
        assertEq(token.owner(), safe);
    }

    // ---------------------------------------------------------------- with the ledger

    function _vaultWithBurnVault(uint256 amount) internal returns (SweepLedger ledger, address relayer) {
        relayer = makeAddr("relayer");
        ledger = new SweepLedger(token, safe, safe, relayer, type(uint256).max);
        vm.startPrank(safe);
        token.approve(address(ledger), amount);
        ledger.deposit(SweepLedger.Vault.Burn, amount);
        vm.stopPrank();
    }

    function _burnMove(uint256 amount) internal returns (SweepLedger.Move[] memory moves) {
        moves = new SweepLedger.Move[](1);
        moves[0] = SweepLedger.Move({
            from: SweepLedger.Vault.Burn, to: SweepLedger.Target.Burned, amount: amount, kind: 10, ref: _ref(), data: ""
        });
    }

    /// Burning from the Burn vault lowers the total supply of the real token.
    function test_vaultBurnReducesSupply() public {
        (SweepLedger ledger, address relayer) = _vaultWithBurnVault(1_000e18);
        SweepLedger.Move[] memory moves = _burnMove(400e18);
        vm.prank(relayer);
        ledger.moveBatch(1, moves);

        assertEq(token.totalSupply(), 999_666_333e18 - 400e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 600e18);
        assertEq(token.balanceOf(ledger.vaultAddress(SweepLedger.Vault.Burn)), 600e18);
        assertEq(token.balanceOf(address(ledger)), 0);
    }

    /// A paused token stops ledger burns too; the batch reverts and no seq is consumed.
    function test_tokenPauseStopsVaultBurn() public {
        (SweepLedger ledger, address relayer) = _vaultWithBurnVault(1_000e18);
        vm.prank(safe);
        token.pause();

        SweepLedger.Move[] memory moves = _burnMove(400e18);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(relayer);
        ledger.moveBatch(1, moves);
        assertEq(ledger.nextSeq(), 1);
    }
}

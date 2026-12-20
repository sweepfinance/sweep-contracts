// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";
import {SweepVault} from "../../src/SweepVault.sol";
import {MockSweep} from "../mocks/MockSweep.sol";

contract SweepVaultTest is Test {
    uint256 internal _refs;

    function _ref() internal returns (bytes32) {
        return bytes32(++_refs);
    }

    SweepLedger internal ledger;
    MockSweep internal sweep;

    address internal safe = makeAddr("safe");
    address internal relayer = makeAddr("relayer");
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        sweep = new MockSweep();
        ledger = new SweepLedger(sweep, safe, safe, relayer, type(uint256).max);
        sweep.mint(safe, 10_000_000e18);
        vm.startPrank(safe);
        sweep.approve(address(ledger), type(uint256).max);
        ledger.deposit(SweepLedger.Vault.Users, 1_000_000e18);
        ledger.deposit(SweepLedger.Vault.Game, 1_000_000e18);
        vm.stopPrank();
    }

    function _vault(SweepLedger.Vault b) internal view returns (address) {
        return ledger.vaultAddress(b);
    }

    function _mv(SweepLedger.Vault from, SweepLedger.Target to, uint256 amount)
        internal
        returns (SweepLedger.Move memory)
    {
        return SweepLedger.Move({from: from, to: to, amount: amount, kind: 0, ref: _ref(), data: ""});
    }

    function _send(SweepLedger.Move[] memory moves) internal {
        uint64 seq = ledger.nextSeq();
        vm.prank(relayer);
        ledger.moveBatch(seq, moves);
    }

    function test_vaultDeploysFiveDistinctVaults() public view {
        address[5] memory all = ledger.vaultAddresses();
        for (uint8 i; i < 5; ++i) {
            SweepVault vault = SweepVault(all[i]);
            assertEq(all[i], _vault(SweepLedger.Vault(i)));
            assertEq(vault.ledger(), address(ledger));
            assertEq(address(vault.token()), address(sweep));
            assertGt(all[i].code.length, 0);
            for (uint8 j = i + 1; j < 5; ++j) {
                assertTrue(all[i] != all[j]);
            }
        }
    }

    function test_onlyLedgerCanMoveOrBurn() public {
        SweepVault users = SweepVault(_vault(SweepLedger.Vault.Users));
        address[3] memory callers = [attacker, relayer, safe];
        for (uint256 i; i < callers.length; ++i) {
            vm.startPrank(callers[i]);
            vm.expectRevert(SweepVault.NotLedger.selector);
            users.send(callers[i], 1);
            vm.expectRevert(SweepVault.NotLedger.selector);
            users.burn(1);
            vm.stopPrank();
        }
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 1_000_000e18);
    }

    function test_depositGoesStraightToVaultAddress() public {
        vm.expectEmit(address(sweep));
        emit IERC20.Transfer(safe, _vault(SweepLedger.Vault.Reward), 5e18);
        vm.prank(safe);
        ledger.deposit(SweepLedger.Vault.Reward, 5e18);
        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Reward)), 5e18);
        assertEq(sweep.balanceOf(address(ledger)), 0);
    }

    function test_movesAreRealTransfersBetweenVaultAddresses() public {
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 100e18);
        moves[1] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 3e18);

        vm.expectEmit(address(sweep));
        emit IERC20.Transfer(_vault(SweepLedger.Vault.Users), _vault(SweepLedger.Vault.Game), 100e18);
        vm.expectEmit(address(sweep));
        emit IERC20.Transfer(_vault(SweepLedger.Vault.Users), _vault(SweepLedger.Vault.Burn), 3e18);
        _send(moves);

        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Users)), 1_000_000e18 - 103e18);
        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Game)), 1_000_100e18);
        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Burn)), 3e18);
    }

    function test_burnIsARealBurnFromTheBurnVault() public {
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 7e18);
        moves[1] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 7e18);
        uint256 supply = sweep.totalSupply();

        vm.expectEmit(address(sweep));
        emit IERC20.Transfer(_vault(SweepLedger.Vault.Burn), address(0), 7e18);
        _send(moves);

        assertEq(sweep.totalSupply(), supply - 7e18);
        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Burn)), 0);
    }

    function test_pendingBurnIsNotSpentTwiceInOneBatch() public {
        SweepLedger.Move[] memory fill = new SweepLedger.Move[](1);
        fill[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 10e18);
        _send(fill);

        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 10e18);
        moves[1] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Users, 1e18);
        uint64 seq = ledger.nextSeq();
        vm.expectRevert(abi.encodeWithSelector(SweepLedger.InsufficientVault.selector, SweepLedger.Vault.Burn, 0, 1e18));
        vm.prank(relayer);
        ledger.moveBatch(seq, moves);

        moves[1] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 1);
        vm.expectRevert(abi.encodeWithSelector(SweepLedger.InsufficientVault.selector, SweepLedger.Vault.Burn, 0, 1));
        vm.prank(relayer);
        ledger.moveBatch(seq, moves);

        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Burn)), 10e18);
        assertEq(ledger.nextSeq(), seq);
    }

    function test_refundAndBurnFromBurnVaultInOneBatch() public {
        SweepLedger.Move[] memory fill = new SweepLedger.Move[](1);
        fill[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 10e18);
        _send(fill);

        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 6e18);
        moves[1] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Users, 4e18);
        _send(moves);

        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Burn)), 0);
        assertEq(sweep.balanceOf(_vault(SweepLedger.Vault.Users)), 1_000_000e18 - 6e18);
    }

    function test_tokensSentToAVaultCountForThatVault() public {
        address referral = _vault(SweepLedger.Vault.Referral);
        sweep.mint(attacker, 3e18);
        vm.prank(attacker);
        assertTrue(IERC20(address(sweep)).transfer(referral, 3e18));

        assertEq(ledger.balanceOf(SweepLedger.Vault.Referral), 3e18);
        assertEq(ledger.unallocated(), 0);

        SweepLedger.Move[] memory moves = new SweepLedger.Move[](1);
        moves[0] = _mv(SweepLedger.Vault.Referral, SweepLedger.Target.Users, 3e18);
        _send(moves);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Referral), 0);
    }

    function test_withdrawIsARealTransferFromTheVault() public {
        address to = makeAddr("treasury");
        vm.expectEmit(address(sweep));
        emit IERC20.Transfer(_vault(SweepLedger.Vault.Game), to, 50e18);
        vm.prank(safe);
        ledger.withdraw(SweepLedger.Vault.Game, to, 50e18);
        assertEq(sweep.balanceOf(to), 50e18);
    }

    function test_allocateExcessMovesLedgerHeldTokensIntoAVault() public {
        sweep.mint(address(ledger), 2e18);
        vm.expectEmit(address(sweep));
        emit IERC20.Transfer(address(ledger), _vault(SweepLedger.Vault.Users), 2e18);
        vm.prank(safe);
        ledger.allocateExcess(SweepLedger.Vault.Users);
        assertEq(sweep.balanceOf(address(ledger)), 0);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 1_000_002e18);
    }
}

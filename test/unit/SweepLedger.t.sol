// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";
import {MockSweep} from "../mocks/MockSweep.sol";

contract SweepLedgerTest is Test {
    uint256 internal _refs;

    function _ref() internal returns (bytes32) {
        return bytes32(++_refs);
    }

    SweepLedger internal ledger;
    MockSweep internal sweep;

    address internal safe = makeAddr("safe");
    address internal relayer = makeAddr("relayer");
    address internal attacker = makeAddr("attacker");

    // Example action kinds (the backend's kind codes).
    uint8 internal constant KIND_MARKET_BUY = 1;
    uint8 internal constant KIND_EPOCH_REWARD = 9;
    uint8 internal constant KIND_EPOCH_BURN = 10;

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

    // ---------------------------------------------------------------- helpers

    /// Total SWEEP burned (removed from totalSupply).
    function _burned() internal view returns (uint256) {
        return sweep.burnedTotal();
    }

    function _mv(SweepLedger.Vault from, SweepLedger.Target to, uint256 amount, uint8 kind)
        internal
        returns (SweepLedger.Move memory)
    {
        return SweepLedger.Move({from: from, to: to, amount: amount, kind: kind, ref: _ref(), data: ""});
    }

    function _one(SweepLedger.Move memory m) internal pure returns (SweepLedger.Move[] memory a) {
        a = new SweepLedger.Move[](1);
        a[0] = m;
    }

    function _send(SweepLedger.Move[] memory moves) internal {
        uint64 seq = ledger.nextSeq();
        vm.prank(relayer);
        ledger.moveBatch(seq, moves);
    }

    function _sendReverts(bytes4 err, SweepLedger.Move[] memory moves) internal {
        _sendReverts(abi.encodeWithSelector(err), moves);
    }

    function _sendReverts(bytes memory err, SweepLedger.Move[] memory moves) internal {
        uint64 seq = ledger.nextSeq();
        vm.expectRevert(err);
        vm.prank(relayer);
        ledger.moveBatch(seq, moves);
    }

    /// Market buy: 1000 SWEEP stake + 5.1% fee (49/2/49) in one tx.
    function _marketBuy() internal returns (SweepLedger.Move[] memory a) {
        a = new SweepLedger.Move[](4);
        a[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1000e18, KIND_MARKET_BUY);
        a[1] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Reward, 24.99e18, KIND_MARKET_BUY);
        a[2] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Referral, 1.02e18, KIND_MARKET_BUY);
        a[3] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 24.99e18, KIND_MARKET_BUY);
    }

    // ---------------------------------------------------------------- deploy

    function test_constructor() public view {
        assertEq(address(ledger.token()), address(sweep));
        assertEq(ledger.owner(), safe);
        assertEq(ledger.relayer(), relayer);
        assertEq(ledger.nextSeq(), 1);
    }

    function test_constructor_rejectsZero() public {
        vm.expectRevert(SweepLedger.ZeroAddress.selector);
        new SweepLedger(sweep, safe, safe, address(0), 1);
        vm.expectRevert(SweepLedger.ZeroAddress.selector);
        new SweepLedger(MockSweep(address(0)), safe, safe, relayer, 1);
    }

    // ---------------------------------------------------------------- moveBatch

    function test_feeSplitInOneTx() public {
        _send(_marketBuy());

        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 1_000_000e18 - 1051e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Game), 1_001_000e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Reward), 24.99e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Referral), 1.02e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 24.99e18);
        assertEq(ledger.nextSeq(), 5);
        assertEq(_vaultTokens(), ledger.totalInVaults());
        assertEq(sweep.balanceOf(address(ledger)), 0);
    }

    function test_emitsMovedWithSeqAndData() public {
        SweepLedger.Move memory m = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 10e18, KIND_MARKET_BUY);
        m.ref = keccak256("outbox:42");
        m.data = abi.encode(uint256(51e15), uint256(0.012e18), keccak256("seed"));

        vm.expectEmit(address(ledger));
        emit SweepLedger.Moved(
            1, SweepLedger.Vault.Users, SweepLedger.Target.Game, 10e18, KIND_MARKET_BUY, m.ref, m.data
        );
        _send(_one(m));
    }

    function test_onlyRelayer() public {
        SweepLedger.Move[] memory moves = _marketBuy();
        vm.expectRevert(SweepLedger.NotRelayer.selector);
        vm.prank(attacker);
        ledger.moveBatch(1, moves);

        vm.expectRevert(SweepLedger.NotRelayer.selector);
        vm.prank(safe);
        ledger.moveBatch(1, moves);
    }

    function test_seqMustMatch() public {
        SweepLedger.Move[] memory moves = _marketBuy();
        vm.prank(relayer);
        ledger.moveBatch(1, moves);

        // Sending the same batch again (replay) reverts.
        vm.expectRevert(abi.encodeWithSelector(SweepLedger.WrongSeq.selector, uint64(5), uint64(1)));
        vm.prank(relayer);
        ledger.moveBatch(1, moves);

        // Skipping ahead reverts too.
        vm.expectRevert(abi.encodeWithSelector(SweepLedger.WrongSeq.selector, uint64(5), uint64(6)));
        vm.prank(relayer);
        ledger.moveBatch(6, moves);
    }

    function test_emptyBatchReverts() public {
        vm.expectRevert(SweepLedger.EmptyBatch.selector);
        vm.prank(relayer);
        ledger.moveBatch(1, new SweepLedger.Move[](0));
    }

    function test_zeroAmountReverts() public {
        _sendReverts(SweepLedger.ZeroAmount.selector, _one(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 0, 0)));
    }

    function test_allowedRoutes() public view {
        // Matches the allowed-route table, written independently of the contract.
        bool[6][5] memory expected = [
            // Users  Game   Reward Referral Burn   Burned
            [false, true, true, true, true, false], // Users
            [true, false, true, true, true, false], // Game
            [true, false, false, false, false, false], // Reward
            [true, false, false, false, false, false], // Referral
            [true, false, false, false, false, true] // Burn
        ];
        for (uint8 f; f < 5; ++f) {
            for (uint8 t; t < 6; ++t) {
                assertEq(ledger.isRouteAllowed(SweepLedger.Vault(f), SweepLedger.Target(t)), expected[f][t]);
            }
        }
    }

    function test_forbiddenRouteReverts() public {
        // No Users → Burned: the player side can never be burned directly.
        _sendReverts(
            abi.encodeWithSelector(
                SweepLedger.RouteNotAllowed.selector, SweepLedger.Vault.Users, SweepLedger.Target.Burned
            ),
            _one(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Burned, 1e18, 0))
        );

        // No Reward → Game.
        _sendReverts(
            abi.encodeWithSelector(
                SweepLedger.RouteNotAllowed.selector, SweepLedger.Vault.Reward, SweepLedger.Target.Game
            ),
            _one(_mv(SweepLedger.Vault.Reward, SweepLedger.Target.Game, 1e18, 0))
        );
    }

    function test_selfMoveReverts() public {
        _sendReverts(
            abi.encodeWithSelector(
                SweepLedger.RouteNotAllowed.selector, SweepLedger.Vault.Game, SweepLedger.Target.Game
            ),
            _one(_mv(SweepLedger.Vault.Game, SweepLedger.Target.Game, 1e18, 0))
        );
    }

    function test_insufficientVaultRevertsWholeBatch() public {
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Reward, 10e18, 0);
        moves[1] = _mv(SweepLedger.Vault.Reward, SweepLedger.Target.Users, 11e18, 0);

        _sendReverts(
            abi.encodeWithSelector(SweepLedger.InsufficientVault.selector, SweepLedger.Vault.Reward, 10e18, 11e18),
            moves
        );

        // Nothing changed and no seq was consumed.
        assertEq(ledger.balanceOf(SweepLedger.Vault.Reward), 0);
        assertEq(ledger.nextSeq(), 1);
    }

    function test_movesInBatchSeeEarlierMoves() public {
        // Within one batch the fee first enters Reward, then the epoch returns it to Users.
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Reward, 10e18, 0);
        moves[1] = _mv(SweepLedger.Vault.Reward, SweepLedger.Target.Users, 10e18, KIND_EPOCH_REWARD);
        _send(moves);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 1_000_000e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Reward), 0);
    }

    // ---------------------------------------------------------------- replay

    function _withRef(SweepLedger.Move memory m, bytes32 ref) internal pure returns (SweepLedger.Move memory) {
        m.ref = ref;
        return m;
    }

    function test_operationCannotBeRecordedTwice() public {
        SweepLedger.Move[] memory buy = _marketBuy();
        for (uint256 i; i < buy.length; ++i) {
            buy[i].ref = keccak256("order-1");
        }
        _send(buy);
        assertTrue(ledger.recorded(keccak256("order-1")));
        uint256 users = ledger.balanceOf(SweepLedger.Vault.Users);

        _sendReverts(abi.encodeWithSelector(SweepLedger.AlreadyRecorded.selector, keccak256("order-1")), buy);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), users);
        assertEq(ledger.nextSeq(), 5);
    }

    function test_batchWithOneReplayedOperationMovesNothing() public {
        _send(_one(_withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1e18, 0), keccak256("old"))));

        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 2e18, 0), keccak256("new"));
        moves[1] = _withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1e18, 0), keccak256("old"));
        _sendReverts(abi.encodeWithSelector(SweepLedger.AlreadyRecorded.selector, keccak256("old")), moves);

        assertFalse(ledger.recorded(keccak256("new")));
        assertEq(ledger.balanceOf(SweepLedger.Vault.Game), 1_000_001e18);
    }

    function test_operationMovesMustBeAdjacent() public {
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](3);
        moves[0] = _withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1e18, 0), keccak256("a"));
        moves[1] = _withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1e18, 0), keccak256("b"));
        moves[2] = _withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Reward, 1e18, 0), keccak256("a"));
        _sendReverts(abi.encodeWithSelector(SweepLedger.AlreadyRecorded.selector, keccak256("a")), moves);
    }

    function test_emptyRefReverts() public {
        _sendReverts(
            SweepLedger.EmptyRef.selector,
            _one(_withRef(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1e18, 0), bytes32(0)))
        );
    }

    // ---------------------------------------------------------------- epoch

    function test_hourlyEpoch_rewardReferralAndBurnInOneTx() public {
        _send(_marketBuy());

        bytes32 rewardRoot = keccak256("reward-root");
        bytes32 referralRoot = keccak256("referral-root");
        SweepLedger.Move[] memory epoch = new SweepLedger.Move[](3);
        epoch[0] = _mv(SweepLedger.Vault.Reward, SweepLedger.Target.Users, 24.99e18, KIND_EPOCH_REWARD);
        epoch[0].data = abi.encode(rewardRoot);
        epoch[1] = _mv(SweepLedger.Vault.Referral, SweepLedger.Target.Users, 1.02e18, KIND_EPOCH_REWARD);
        epoch[1].data = abi.encode(referralRoot);
        epoch[2] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 24.99e18, KIND_EPOCH_BURN);
        _send(epoch);

        assertEq(ledger.balanceOf(SweepLedger.Vault.Reward), 0);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Referral), 0);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 0);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 1_000_000e18 - 1000e18 - 24.99e18);
        assertEq(_burned(), 24.99e18);
        assertEq(_vaultTokens(), ledger.totalInVaults());
        assertEq(sweep.balanceOf(address(ledger)), 0);
    }

    function test_burnVaultBurnsAndReducesSupply() public {
        uint256 amount = 5_000_000e18; // no per-move limit in the contract; the backend enforces it
        sweep.mint(safe, amount);
        vm.prank(safe);
        ledger.deposit(SweepLedger.Vault.Burn, amount);

        _send(_one(_mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, amount, KIND_EPOCH_BURN)));
        assertEq(_burned(), amount);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 0);
    }

    function test_pausedBurnVaultStopsBurnButNotFees() public {
        _fillBurn(10e18);
        vm.prank(safe);
        ledger.pauseVault(SweepLedger.Vault.Burn);

        _sendReverts(
            abi.encodeWithSelector(SweepLedger.VaultIsPaused.selector, SweepLedger.Vault.Burn),
            _one(_mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 10e18, KIND_EPOCH_BURN))
        );

        // Fees keep flowing in, the game does not stop.
        _send(_one(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 1e18, KIND_MARKET_BUY)));
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 11e18);
        assertEq(_burned(), 0);
    }

    function test_stolenRelayer_safePausesAndRotates() public {
        address thief = relayer;
        address next = makeAddr("relayer2");
        vm.startPrank(safe);
        for (uint8 b; b < 5; ++b) {
            ledger.pauseVault(SweepLedger.Vault(b));
        }
        ledger.setRelayer(next);
        for (uint8 b; b < 5; ++b) {
            ledger.unpauseVault(SweepLedger.Vault(b));
        }
        vm.stopPrank();

        SweepLedger.Move[] memory moves = _marketBuy();
        vm.expectRevert(SweepLedger.NotRelayer.selector);
        vm.prank(thief);
        ledger.moveBatch(1, moves);

        vm.prank(next);
        ledger.moveBatch(1, moves);
        assertEq(ledger.nextSeq(), 5);
    }

    function test_marketVoidRefundFromFeeVaults() public {
        _send(_marketBuy());
        SweepLedger.Move[] memory refund = new SweepLedger.Move[](4);
        refund[0] = _mv(SweepLedger.Vault.Game, SweepLedger.Target.Users, 1000e18, 0);
        refund[1] = _mv(SweepLedger.Vault.Reward, SweepLedger.Target.Users, 24.99e18, 0);
        refund[2] = _mv(SweepLedger.Vault.Referral, SweepLedger.Target.Users, 1.02e18, 0);
        refund[3] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Users, 24.99e18, 0);
        _send(refund);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 1_000_000e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Game), 1_000_000e18);
    }

    // ---------------------------------------------------------------- pause

    function test_pausedVaultBlocksOutflowOnly() public {
        vm.prank(safe);
        ledger.pauseVault(SweepLedger.Vault.Game);

        _sendReverts(
            abi.encodeWithSelector(SweepLedger.VaultIsPaused.selector, SweepLedger.Vault.Game),
            _one(_mv(SweepLedger.Vault.Game, SweepLedger.Target.Users, 1e18, 0))
        );

        // Inflow to Game stays open and the other vaults keep working.
        _send(_one(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1e18, 0)));
        _send(_one(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Reward, 1e18, 0)));

        vm.prank(safe);
        ledger.unpauseVault(SweepLedger.Vault.Game);
        _send(_one(_mv(SweepLedger.Vault.Game, SweepLedger.Target.Users, 1e18, 0)));
    }

    function test_pauseOnlyOwner() public {
        vm.expectRevert(SweepLedger.NotGuardianOrOwner.selector);
        vm.prank(relayer);
        ledger.pauseVault(SweepLedger.Vault.Users);
    }

    // ---------------------------------------------------------------- Safe

    function test_depositOnlyOwner() public {
        sweep.mint(attacker, 1e18);
        vm.startPrank(attacker);
        sweep.approve(address(ledger), 1e18);
        vm.expectRevert(SweepLedger.NotGuardianOrOwner.selector);
        ledger.deposit(SweepLedger.Vault.Users, 1e18);
        vm.stopPrank();
    }

    function test_depositZeroReverts() public {
        vm.expectRevert(SweepLedger.ZeroAmount.selector);
        vm.prank(safe);
        ledger.deposit(SweepLedger.Vault.Users, 0);
    }

    function test_withdraw() public {
        address to = makeAddr("swap");
        vm.prank(safe);
        ledger.withdraw(SweepLedger.Vault.Game, to, 5e18);
        assertEq(sweep.balanceOf(to), 5e18);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Game), 1_000_000e18 - 5e18);
    }

    function test_withdrawWorksOnPausedVault() public {
        vm.startPrank(safe);
        ledger.pauseVault(SweepLedger.Vault.Users);
        ledger.withdraw(SweepLedger.Vault.Users, safe, 1_000_000e18);
        vm.stopPrank();
        assertEq(ledger.balanceOf(SweepLedger.Vault.Users), 0);
    }

    function test_withdrawGuards() public {
        vm.startPrank(safe);
        vm.expectRevert(SweepLedger.ZeroAddress.selector);
        ledger.withdraw(SweepLedger.Vault.Game, address(0), 1);
        vm.expectRevert(SweepLedger.ZeroAmount.selector);
        ledger.withdraw(SweepLedger.Vault.Game, safe, 0);
        vm.expectRevert(abi.encodeWithSelector(SweepLedger.InsufficientVault.selector, SweepLedger.Vault.Reward, 0, 1));
        ledger.withdraw(SweepLedger.Vault.Reward, safe, 1);
        vm.stopPrank();

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, relayer));
        vm.prank(relayer);
        ledger.withdraw(SweepLedger.Vault.Game, relayer, 1);
    }

    function test_setRelayer() public {
        address next = makeAddr("relayer2");
        vm.prank(safe);
        ledger.setRelayer(next);
        assertEq(ledger.relayer(), next);

        // The old relayer can no longer move anything.
        SweepLedger.Move[] memory moves = _marketBuy();
        vm.expectRevert(SweepLedger.NotRelayer.selector);
        vm.prank(relayer);
        ledger.moveBatch(1, moves);

        vm.prank(next);
        ledger.moveBatch(1, moves);
    }

    function test_setRelayerGuards() public {
        vm.expectRevert(SweepLedger.ZeroAddress.selector);
        vm.prank(safe);
        ledger.setRelayer(address(0));

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, relayer));
        vm.prank(relayer);
        ledger.setRelayer(relayer);
    }

    function test_setGuardian() public {
        address next = makeAddr("guardian2");
        vm.expectEmit(true, true, false, false, address(ledger));
        emit SweepLedger.GuardianChanged(safe, next);
        vm.prank(safe);
        ledger.setGuardian(next);
        assertEq(ledger.guardian(), next);

        // The new guardian can pause a vault immediately.
        vm.prank(next);
        ledger.pauseVault(SweepLedger.Vault.Game);
        assertTrue(ledger.isPaused(SweepLedger.Vault.Game));
    }

    function test_setGuardianGuards() public {
        vm.expectRevert(SweepLedger.ZeroAddress.selector);
        vm.prank(safe);
        ledger.setGuardian(address(0));

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, relayer));
        vm.prank(relayer);
        ledger.setGuardian(relayer);
    }

    function test_balancesView() public {
        _send(_marketBuy());
        uint256[5] memory b = ledger.balances();
        for (uint256 i; i < 5; ++i) {
            assertEq(b[i], ledger.balanceOf(SweepLedger.Vault(i)));
        }
        assertEq(b[uint256(SweepLedger.Vault.Users)], 1_000_000e18 - 1051e18);
        assertEq(b[uint256(SweepLedger.Vault.Game)], 1_001_000e18);
    }

    function test_allocateExcess() public {
        sweep.mint(address(ledger), 7e18); // someone transferred directly to the contract
        assertEq(ledger.unallocated(), 7e18);

        vm.prank(safe);
        ledger.allocateExcess(SweepLedger.Vault.Game);
        assertEq(ledger.unallocated(), 0);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Game), 1_000_007e18);

        vm.expectRevert(SweepLedger.NothingToAllocate.selector);
        vm.prank(safe);
        ledger.allocateExcess(SweepLedger.Vault.Game);
    }

    function test_renounceDisabled() public {
        vm.expectRevert(SweepLedger.RenounceDisabled.selector);
        vm.prank(safe);
        ledger.renounceOwnership();
    }

    function test_ownershipTwoStep() public {
        address newSafe = makeAddr("newSafe");
        vm.prank(safe);
        ledger.transferOwnership(newSafe);
        assertEq(ledger.owner(), safe);
        vm.prank(newSafe);
        ledger.acceptOwnership();
        assertEq(ledger.owner(), newSafe);
    }

    // ---------------------------------------------------------------- burn cap

    function _setCap(uint256 cap) internal {
        vm.prank(safe);
        ledger.setBurnCapPerHour(cap);
    }

    function _burnMove(uint256 amount) internal returns (SweepLedger.Move[] memory) {
        return _one(_mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, amount, KIND_EPOCH_BURN));
    }

    function test_burnCap_exceededReverts() public {
        _setCap(100e18);
        _fillBurn(500e18);
        _sendReverts(abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 100e18, 0, 101e18), _burnMove(101e18));
        _send(_burnMove(100e18));
        assertEq(_burned(), 100e18);
        assertEq(ledger.burnedInWindow(), 100e18);
    }

    function test_burnCap_accumulatesAcrossBatches() public {
        _setCap(100e18);
        _fillBurn(500e18);
        _send(_burnMove(60e18));
        _sendReverts(
            abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 100e18, 60e18, 41e18), _burnMove(41e18)
        );
        _send(_burnMove(40e18));
        assertEq(_burned(), 100e18);
    }

    function test_burnCap_accumulatesWithinBatch() public {
        _setCap(100e18);
        _fillBurn(500e18);
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](2);
        moves[0] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 60e18, KIND_EPOCH_BURN);
        moves[1] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 41e18, KIND_EPOCH_BURN);
        uint64 seq = ledger.nextSeq();
        _sendReverts(abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 100e18, 0, 101e18), moves);
        // Whole batch reverted: nothing moved, seq unchanged.
        assertEq(ledger.nextSeq(), seq);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 500e18);
        assertEq(_burned(), 0);
    }

    function test_burnCap_noDoubleAtHourBoundary() public {
        _setCap(100e18);
        _fillBurn(500e18);
        vm.warp(10 hours + 59 minutes);
        _send(_burnMove(100e18));
        // The hour changed, but the full cap was already burned in the last 60 minutes.
        vm.warp(11 hours);
        _sendReverts(
            abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 100e18, 100e18, 1e18), _burnMove(1e18)
        );
        vm.warp(12 hours - 1); // the 10:55 slot is still in the window
        _sendReverts(
            abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 100e18, 100e18, 1e18), _burnMove(1e18)
        );
        vm.warp(12 hours); // the 10:55 slot has left the window
        assertEq(ledger.burnedInWindow(), 0);
        _send(_burnMove(100e18));
        assertEq(_burned(), 200e18);
        assertEq(ledger.burnedInWindow(), 100e18);
    }

    function test_burnCap_windowSlides() public {
        _setCap(100e18);
        _fillBurn(500e18);
        vm.warp(10 hours);
        _send(_burnMove(60e18));
        vm.warp(10 hours + 30 minutes);
        _send(_burnMove(40e18));
        assertEq(ledger.burnedInWindow(), 100e18);

        // The 10:00 slot drops out at 11:05; the 40 burned at 10:30 still counts.
        vm.warp(11 hours + 5 minutes);
        assertEq(ledger.burnedInWindow(), 40e18);
        _sendReverts(
            abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 100e18, 40e18, 61e18), _burnMove(61e18)
        );
        _send(_burnMove(60e18));
        assertEq(ledger.burnedInWindow(), 100e18);
    }

    function test_burnCap_zeroBlocksBurnOnly() public {
        _setCap(0);
        _fillBurn(10e18);
        _sendReverts(abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, 0, 0, 1e18), _burnMove(1e18));
        // Other moves still work.
        _send(_marketBuy());
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), 10e18 + 24.99e18);
    }

    function test_burnCap_onlyOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, relayer));
        vm.prank(relayer);
        ledger.setBurnCapPerHour(1);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, attacker));
        vm.prank(attacker);
        ledger.setBurnCapPerHour(1);

        vm.expectEmit(address(ledger));
        emit SweepLedger.BurnCapChanged(type(uint256).max, 5e18);
        _setCap(5e18);
        assertEq(ledger.burnCapPerHour(), 5e18);
    }

    function testFuzz_burnCapNeverExceeded(uint256 cap, uint256[6] memory amounts, uint16[6] memory gaps) public {
        cap = bound(cap, 0, 1_000e18);
        _setCap(cap);
        _fillBurn(500_000e18);
        uint256[6] memory times;
        uint256[6] memory burned;
        uint256 t = 1_000 hours;
        for (uint256 i; i < 6; ++i) {
            t += bound(gaps[i], 0, 90 minutes);
            vm.warp(t);
            uint256 amount = bound(amounts[i], 1, 2_000e18);
            // Model: burns in this 5-minute slot and the previous 12 slots.
            uint256 used;
            for (uint256 j; j < i; ++j) {
                if (times[j] / 5 minutes + 13 > t / 5 minutes) used += burned[j];
            }
            assertEq(ledger.burnedInWindow(), used);
            if (used + amount > cap) {
                _sendReverts(
                    abi.encodeWithSelector(SweepLedger.BurnCapExceeded.selector, cap, used, amount), _burnMove(amount)
                );
            } else {
                _send(_burnMove(amount));
                times[i] = t;
                burned[i] = amount;
            }
            // The total burned in the last 60 minutes never exceeds the cap.
            uint256 inHour;
            for (uint256 j; j <= i; ++j) {
                if (burned[j] != 0 && times[j] + 1 hours >= t) inHour += burned[j];
            }
            assertLe(inHour, cap);
        }
    }

    // ---------------------------------------------------------------- fuzz

    function testFuzz_moveConservesTotal(uint8 f, uint8 t, uint256 amount) public {
        SweepLedger.Vault from = SweepLedger.Vault(bound(f, 0, 4));
        SweepLedger.Target to = SweepLedger.Target(bound(t, 0, 5));
        vm.assume(ledger.isRouteAllowed(from, to) && to != SweepLedger.Target.Burned);
        // The fee vaults start empty; fill them from Users first.
        if (ledger.balanceOf(from) == 0) {
            _send(_one(_mv(SweepLedger.Vault.Users, SweepLedger.Target(uint8(from)), 1_000e18, 0)));
        }
        amount = bound(amount, 1, ledger.balanceOf(from));

        uint256 before = ledger.totalInVaults();
        _send(_one(_mv(from, to, amount, 0)));
        assertEq(ledger.totalInVaults(), before);
        assertEq(_vaultTokens(), ledger.totalInVaults());
        assertEq(sweep.balanceOf(address(ledger)), 0);
    }

    function testFuzz_burnExactAmount(uint256 fill, uint256 amount) public {
        fill = bound(fill, 1, 1_000_000e18);
        amount = bound(amount, 1, fill);
        _fillBurn(fill);

        _send(_one(_mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, amount, KIND_EPOCH_BURN)));
        assertEq(_burned(), amount);
        assertEq(ledger.balanceOf(SweepLedger.Vault.Burn), fill - amount);
        assertEq(_vaultTokens(), ledger.totalInVaults());
        assertEq(sweep.balanceOf(address(ledger)), 0);
    }

    // ---------------------------------------------------------------- utils

    /// SWEEP held by the five vault addresses, read from the token rather than from the ledger.
    function _vaultTokens() internal view returns (uint256 total) {
        for (uint8 b; b < 5; ++b) {
            total += sweep.balanceOf(ledger.vaultAddress(SweepLedger.Vault(b)));
        }
    }

    function _fillBurn(uint256 amount) internal {
        _send(_one(_mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, amount, KIND_MARKET_BUY)));
    }
}

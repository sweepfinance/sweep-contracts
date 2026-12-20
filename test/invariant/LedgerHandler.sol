// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";
import {MockSweep} from "../mocks/MockSweep.sol";

/// @dev Actions the fuzzer calls in the invariant test: relayer moves, Safe operations and unauthorized attempts.
contract LedgerHandler is Test {
    uint256 internal _refs;

    function _ref() internal returns (bytes32) {
        return bytes32(++_refs);
    }

    SweepLedger public ledger;
    MockSweep public sweep;
    address public safe;
    address public relayer;

    uint256 public ghostDeposited;
    uint256 public ghostWithdrawn;
    uint256 public ghostBurned;
    uint256 public ghostMoves;
    bool public ghostUnauthorizedSuccess;
    bool public ghostCapBroken;
    bool public ghostReplaySucceeded;
    bytes32[] internal _usedRefs;
    /// Max SWEEP burned within any 60 minutes (rolling), as observed from totalSupply.
    uint256 public ghostMaxBurnedInHour;
    uint256[] internal _burnTimes;
    uint256[] internal _burnAmounts;

    constructor(SweepLedger vault_, MockSweep sweep_, address safe_, address relayer_) {
        ledger = vault_;
        sweep = sweep_;
        safe = safe_;
        relayer = relayer_;
    }

    // ------------------------------------------------------------ relayer

    function move(uint8 f, uint8 t, uint256 amount, uint8 kind) external {
        SweepLedger.Vault from = SweepLedger.Vault(bound(f, 0, 4));
        SweepLedger.Target to = SweepLedger.Target(bound(t, 0, 5));
        if (!ledger.isRouteAllowed(from, to) || ledger.isPaused(from)) return;
        uint256 bal = ledger.balanceOf(from);
        if (to == SweepLedger.Target.Burned) bal = _min(bal, _burnRoom());
        if (bal == 0) return;
        amount = bound(amount, 1, bal);
        _batch(from, to, amount, kind, _ref());
    }

    /// One trade plus its fee split: 4 moves in the same tx.
    function trade(bool fromGame, uint256 stake, uint16 feeBps, uint16 rewardBps) external {
        SweepLedger.Vault from = fromGame ? SweepLedger.Vault.Game : SweepLedger.Vault.Users;
        SweepLedger.Target counter = fromGame ? SweepLedger.Target.Users : SweepLedger.Target.Game;
        if (ledger.isPaused(from)) return;
        uint256 bal = ledger.balanceOf(from);
        if (bal < 2) return;

        stake = bound(stake, 1, bal / 2);
        uint256 fee = (stake * bound(feeBps, 0, 2_000)) / 10_000;
        uint256 reward = (fee * bound(rewardBps, 0, 10_000)) / 10_000;
        uint256 referral = (fee - reward) / 2;
        uint256 burn = fee - reward - referral;

        SweepLedger.Move[] memory moves = new SweepLedger.Move[](4);
        bytes32 op = _ref();
        uint256 n;
        moves[n++] = _op(from, counter, stake, op);
        if (reward > 0) moves[n++] = _op(from, SweepLedger.Target.Reward, reward, op);
        if (referral > 0) moves[n++] = _op(from, SweepLedger.Target.Referral, referral, op);
        if (burn > 0) moves[n++] = _op(from, SweepLedger.Target.Burn, burn, op);
        assembly {
            mstore(moves, n)
        }
        _send(moves);
    }

    /// Hourly epoch: Reward + Referral → Users and Burn → burned, in one tx.
    function epoch(bytes32 rewardRoot, bytes32 referralRoot) external {
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](3);
        uint256 n;
        uint256 r = ledger.balanceOf(SweepLedger.Vault.Reward);
        uint256 rf = ledger.balanceOf(SweepLedger.Vault.Referral);
        uint256 b = ledger.balanceOf(SweepLedger.Vault.Burn);
        if (r > 0 && !ledger.isPaused(SweepLedger.Vault.Reward)) {
            moves[n] = _m(SweepLedger.Vault.Reward, SweepLedger.Target.Users, r);
            moves[n++].data = abi.encode(rewardRoot);
        }
        if (rf > 0 && !ledger.isPaused(SweepLedger.Vault.Referral)) {
            moves[n] = _m(SweepLedger.Vault.Referral, SweepLedger.Target.Users, rf);
            moves[n++].data = abi.encode(referralRoot);
        }
        // Burn at most what is left of this hour's cap; the backend does the same.
        b = _min(b, _burnRoom());
        if (b > 0 && !ledger.isPaused(SweepLedger.Vault.Burn)) {
            moves[n++] = _m(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, b);
        }
        if (n == 0) return;
        assembly {
            mstore(moves, n)
        }
        _send(moves);
    }

    /// Relayer tries to burn past the hourly cap; it must always revert.
    function burnOverCap(uint256 extra) external {
        if (ledger.isPaused(SweepLedger.Vault.Burn)) return;
        uint256 room = _burnRoom();
        uint256 bal = ledger.balanceOf(SweepLedger.Vault.Burn);
        if (bal <= room) return;
        uint256 amount = bound(extra, room + 1, bal);
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](1);
        moves[0] = _m(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, amount);
        uint64 seq = ledger.nextSeq();
        vm.prank(relayer);
        (bool ok,) = address(ledger).call(abi.encodeCall(ledger.moveBatch, (seq, moves)));
        if (ok) ghostCapBroken = true;
    }

    /// Relayer re-sends an operation that is already on-chain; it must always revert and move nothing.
    function replay(uint256 pick, uint256 amount) external {
        if (_usedRefs.length == 0) return;
        bytes32 ref = _usedRefs[bound(pick, 0, _usedRefs.length - 1)];
        if (ledger.balanceOf(SweepLedger.Vault.Users) == 0) return;
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](1);
        moves[0] = _op(
            SweepLedger.Vault.Users,
            SweepLedger.Target.Game,
            bound(amount, 1, ledger.balanceOf(SweepLedger.Vault.Users)),
            ref
        );
        uint64 seq = ledger.nextSeq();
        vm.prank(relayer);
        (bool ok,) = address(ledger).call(abi.encodeCall(ledger.moveBatch, (seq, moves)));
        if (ok) ghostReplaySucceeded = true;
    }

    /// Time passes (0 to 3 hours).
    function warp(uint256 secs) external {
        vm.warp(block.timestamp + bound(secs, 0, 3 hours));
    }

    // ------------------------------------------------------------ Safe

    function deposit(uint8 vault, uint256 amount) external {
        amount = bound(amount, 1, 1_000_000e18);
        sweep.mint(safe, amount);
        vm.startPrank(safe);
        sweep.approve(address(ledger), amount);
        ledger.deposit(SweepLedger.Vault(bound(vault, 0, 4)), amount);
        vm.stopPrank();
        ghostDeposited += amount;
    }

    function withdraw(uint8 vault, uint256 amount) external {
        SweepLedger.Vault b = SweepLedger.Vault(bound(vault, 0, 4));
        uint256 bal = ledger.balanceOf(b);
        if (bal == 0) return;
        amount = bound(amount, 1, bal);
        vm.prank(safe);
        ledger.withdraw(b, safe, amount);
        ghostWithdrawn += amount;
    }

    function pause(uint8 vault, bool on) external {
        SweepLedger.Vault b = SweepLedger.Vault(bound(vault, 0, 4));
        vm.prank(safe);
        if (on) ledger.pauseVault(b);
        else ledger.unpauseVault(b);
    }

    // ------------------------------------------------------------ unauthorized

    function attack(address who, uint8 action, uint256 amount) external {
        if (who == relayer || who == safe) return;
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](1);
        moves[0] = _m(SweepLedger.Vault.Users, SweepLedger.Target.Game, bound(amount, 1, type(uint128).max));

        uint64 seq = ledger.nextSeq();
        vm.startPrank(who);
        bool ok;
        uint256 a = action % 7;
        if (a == 0) (ok,) = address(ledger).call(abi.encodeCall(ledger.moveBatch, (seq, moves)));
        else if (a == 1) (ok,) = address(ledger).call(abi.encodeCall(ledger.withdraw, (SweepLedger.Vault.Game, who, 1)));
        else if (a == 2) (ok,) = address(ledger).call(abi.encodeCall(ledger.setRelayer, (who)));
        else if (a == 3) (ok,) = address(ledger).call(abi.encodeCall(ledger.pauseVault, (SweepLedger.Vault.Users)));
        else if (a == 4) (ok,) = address(ledger).call(abi.encodeCall(ledger.unpauseVault, (SweepLedger.Vault.Burn)));
        else if (a == 5) (ok,) = address(ledger).call(abi.encodeCall(ledger.allocateExcess, (SweepLedger.Vault.Game)));
        else (ok,) = address(ledger).call(abi.encodeCall(ledger.setBurnCapPerHour, (type(uint256).max)));
        vm.stopPrank();
        if (ok) ghostUnauthorizedSuccess = true;
    }

    // ------------------------------------------------------------ helpers

    function _m(SweepLedger.Vault from, SweepLedger.Target to, uint256 amount)
        internal
        returns (SweepLedger.Move memory)
    {
        return SweepLedger.Move({from: from, to: to, amount: amount, kind: 0, ref: _ref(), data: ""});
    }

    function _op(SweepLedger.Vault from, SweepLedger.Target to, uint256 amount, bytes32 ref)
        internal
        pure
        returns (SweepLedger.Move memory)
    {
        return SweepLedger.Move({from: from, to: to, amount: amount, kind: 0, ref: ref, data: ""});
    }

    function _batch(SweepLedger.Vault from, SweepLedger.Target to, uint256 amount, uint8 kind, bytes32 ref) internal {
        SweepLedger.Move[] memory moves = new SweepLedger.Move[](1);
        moves[0] = SweepLedger.Move({from: from, to: to, amount: amount, kind: kind, ref: ref, data: ""});
        _send(moves);
    }

    function _send(SweepLedger.Move[] memory moves) internal {
        uint256 supplyBefore = sweep.totalSupply();
        uint64 seq = ledger.nextSeq();
        vm.prank(relayer);
        ledger.moveBatch(seq, moves);
        uint256 burned = supplyBefore - sweep.totalSupply();
        ghostBurned += burned;
        ghostMoves += moves.length;
        for (uint256 i; i < moves.length; ++i) {
            if (i == 0 || moves[i].ref != moves[i - 1].ref) _usedRefs.push(moves[i].ref);
        }

        if (burned == 0) return;
        _burnTimes.push(block.timestamp);
        _burnAmounts.push(burned);
        // Total burned in the last 60 minutes, this burn included.
        uint256 inHour;
        for (uint256 i = _burnTimes.length; i > 0; --i) {
            // forge-lint: disable-next-line(block-timestamp)
            if (_burnTimes[i - 1] + 1 hours < block.timestamp) break;
            inHour += _burnAmounts[i - 1];
        }
        if (inHour > ghostMaxBurnedInHour) ghostMaxBurnedInHour = inHour;
    }

    function _burnRoom() internal view returns (uint256) {
        return ledger.burnCapPerHour() - ledger.burnedInWindow();
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }
}

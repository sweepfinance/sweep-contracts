// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test, console} from "forge-std/Test.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";
import {MockSweep} from "../mocks/MockSweep.sol";

/// @dev Gas of the batches the backend sends most: one market buy (4 moves), ten buys in one tx (40 moves) and an
///      hourly epoch with a burn. Run with `forge test --match-contract GasTest -vv`.
contract GasTest is Test {
    uint256 internal _refs;

    function _ref() internal returns (bytes32) {
        return bytes32(++_refs);
    }

    SweepLedger internal ledger;
    MockSweep internal sweep;
    address internal safe = makeAddr("safe");
    address internal relayer = makeAddr("relayer");

    function setUp() public {
        sweep = new MockSweep();
        ledger = new SweepLedger(sweep, safe, safe, relayer, type(uint256).max);
        sweep.mint(safe, 10_000_000e18);
        vm.startPrank(safe);
        sweep.approve(address(ledger), type(uint256).max);
        ledger.deposit(SweepLedger.Vault.Users, 1_000_000e18);
        ledger.deposit(SweepLedger.Vault.Game, 1_000_000e18);
        vm.stopPrank();
        _send(_buys(1));
    }

    function _buys(uint256 count) internal returns (SweepLedger.Move[] memory a) {
        a = new SweepLedger.Move[](count * 4);
        for (uint256 i; i < count; ++i) {
            bytes32 op = _ref();
            a[i * 4] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Game, 1000e18, op);
            a[i * 4 + 1] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Reward, 24.99e18, op);
            a[i * 4 + 2] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Referral, 1.02e18, op);
            a[i * 4 + 3] = _mv(SweepLedger.Vault.Users, SweepLedger.Target.Burn, 24.99e18, op);
        }
    }

    function _mv(SweepLedger.Vault from, SweepLedger.Target to, uint256 amount, bytes32 op)
        internal
        pure
        returns (SweepLedger.Move memory)
    {
        return SweepLedger.Move({
            from: from, to: to, amount: amount, kind: 1, ref: op, data: bytes('{"fee_rate":"0.051"}')
        });
    }

    function _send(SweepLedger.Move[] memory moves) internal returns (uint256 used) {
        uint64 seq = ledger.nextSeq();
        vm.prank(relayer);
        uint256 before = gasleft();
        ledger.moveBatch(seq, moves);
        used = before - gasleft();
    }

    function test_gas_marketBuy() public {
        console.log("market buy, 4 moves:", _send(_buys(1)));
    }

    function test_gas_tenBuys() public {
        console.log("ten buys, 40 moves:", _send(_buys(10)));
    }

    function test_gas_epochWithBurn() public {
        SweepLedger.Move[] memory epoch = new SweepLedger.Move[](3);
        bytes32 op = _ref();
        epoch[0] = _mv(SweepLedger.Vault.Reward, SweepLedger.Target.Users, 24.99e18, op);
        epoch[1] = _mv(SweepLedger.Vault.Referral, SweepLedger.Target.Users, 1.02e18, op);
        epoch[2] = _mv(SweepLedger.Vault.Burn, SweepLedger.Target.Burned, 24.99e18, op);
        console.log("epoch with burn, 3 moves:", _send(epoch));
    }

    function test_gas_deploy() public {
        uint256 before = gasleft();
        new SweepLedger(sweep, safe, safe, relayer, 1);
        console.log("ledger deploy:", before - gasleft());
    }
}

// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {SweepLedger} from "../../src/SweepLedger.sol";
import {MockSweep} from "../mocks/MockSweep.sol";
import {LedgerHandler} from "./LedgerHandler.sol";

/// @dev Rules that must hold after thousands of random call sequences.
contract SweepLedgerInvariantTest is Test {
    SweepLedger internal ledger;
    MockSweep internal sweep;
    LedgerHandler internal handler;

    address internal safe = makeAddr("safe");
    address internal relayer = makeAddr("relayer");
    uint256 internal constant CAP = 50_000e18;

    function setUp() public {
        sweep = new MockSweep();
        ledger = new SweepLedger(sweep, safe, safe, relayer, CAP);
        handler = new LedgerHandler(ledger, sweep, safe, relayer);
        targetContract(address(handler));
    }

    /// The vaults are exactly the SWEEP held by the five vault addresses; the ledger address itself holds nothing.
    function invariant_vaultsEqualTokenBalance() public view {
        uint256 held;
        for (uint8 b; b < 5; ++b) {
            held += sweep.balanceOf(ledger.vaultAddress(SweepLedger.Vault(b)));
        }
        assertEq(ledger.totalInVaults(), held);
        assertEq(sweep.balanceOf(address(ledger)), 0);
        assertEq(ledger.unallocated(), 0);
    }

    /// SWEEP enters only through Safe deposits and leaves only through Safe withdrawals or burns.
    function invariant_conservation() public view {
        assertEq(ledger.totalInVaults(), handler.ghostDeposited() - handler.ghostWithdrawn() - handler.ghostBurned());
        assertEq(sweep.burnedTotal(), handler.ghostBurned());
        assertEq(sweep.totalSupply(), handler.ghostDeposited() - handler.ghostBurned());
    }

    /// Every move consumes one seq; seq advances with no gaps.
    function invariant_seqIsGapless() public view {
        assertEq(uint256(ledger.nextSeq()), handler.ghostMoves() + 1);
    }

    /// Nobody other than the relayer and the Safe can change state.
    function invariant_noUnauthorizedSuccess() public view {
        assertFalse(handler.ghostUnauthorizedSuccess());
    }

    /// SWEEP burned within any 60 minutes never exceeds the hourly cap; a burn above the cap always reverts.
    function invariant_burnCapRespected() public view {
        assertLe(handler.ghostMaxBurnedInHour(), CAP);
        assertLe(ledger.burnedInWindow(), ledger.burnCapPerHour());
        assertEq(ledger.burnCapPerHour(), CAP);
        assertFalse(handler.ghostCapBroken());
    }

    /// An operation already on-chain can never be recorded again.
    function invariant_noReplay() public view {
        assertFalse(handler.ghostReplaySucceeded());
    }

    /// The owner and relayer addresses cannot be changed by unauthorized callers.
    function invariant_rolesUnchanged() public view {
        assertEq(ledger.owner(), safe);
        assertEq(ledger.relayer(), relayer);
    }
}

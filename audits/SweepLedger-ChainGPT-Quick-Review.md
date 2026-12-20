# SweepLedger — ChainGPT AI-Assisted Quick Review

- **Contract:** `SweepLedger` (`src/SweepLedger.sol`)
- **Network:** BNB Smart Chain Mainnet (Chain ID `56`)
- **Deployed Address:** `0xac7B04Edcca4E9cB64118668e5A661dfbbda981F`
- **Provider:** ChainGPT Smart Contract Auditor (Quick Audit — submitted via verified contract source code)
- **Date:** December 20, 2026
- **Critical / High Findings:** **0**

> *Disclaimer from ChainGPT: This is an AI-assisted source review, not a formal verification or an independent security audit.*

---

## Summary Table

| Issue # | Description | Severity | Remediation / Note |
|---|---|---|---|
| 1 | Reentrancy in Vault Interactions (`send` / `burn`) | Medium / Low | Low if `SweepVault` is immutable and only callable by `SweepLedger` (true in production) |
| 2 | Unchecked Arithmetic in `nextSeq` (`uint64(n)`) | Low | Practically unreachable; explicit overflow check is best practice |
| 3 | Owner can unpause vaults paused by guardian | Informational | By design; document operational governance risk |
| 4 | Timestamp manipulation for burn slots | Low | Windowing logic is robust; manipulation limited to adjacent 5-minute slot |
| 7 | `ERC20Burnable` assumption | Medium | Ensure token (`SWEEP`) implements `ERC20Burnable` (verified in `SweepToken`) |
| 11 | Route bitmap maintenance risk | Low | Document that enum changes require updating `ROUTES` constant |
| 14 | Fee-on-transfer token handling | Low | Ensure token is not fee-on-transfer (`SWEEP` has no transfer fees) |
| 16 | Enum input validation (`Vault` / `Target`) | Medium | Note: Solidity `0.8.x` ABI decoder automatically reverts on out-of-range enum values |
| 17 | Unbounded growth of `recorded` mapping | Low | Monitor storage usage over time |

---

## Detailed Findings & Observations

1. **Reentrancy in Vault Interactions (`_move`, `withdraw`, `moveBatch`)** — *Medium if `SweepVault` is untrusted; Low if `SweepVault` is simple, non-upgradeable, and only callable by `SweepLedger`.* In Sweep's deployment, all five `SweepVault` contracts are created by `SweepLedger`'s constructor, are non-upgradeable/ownerless, and enforce `onlyLedger`.
2. **Unchecked Arithmetic in `nextSeq` Update** — *Low.* `nextSeq = seq + uint64(n)` relies on block gas / calldata limits preventing `n >= 2^64`; adding `require(uint64(n) == n)` is optional defense-in-depth.
3. **Owner Can Unpause Guardian-Paused Vaults** — *Informational (by design).* Owner is a `TimelockController` controlled by the Safe multisig, while guardian is the Safe with no delay for emergency stops.
4. **Burn Cap Enforcement and Timestamp Manipulation** — *Low.* `block.timestamp / BURN_SLOT` (5-minute slots, 13-slot rolling window) is robust; minor timestamp variance can only shift a burn into an adjacent slot.
5. **Vault Unpausing Event** — *None.* `unpauseVault` properly emits `VaultUnpaused`.
6. **Access Control on `allocateExcess`** — *None.* Properly restricted to `onlyOwner`.
7. **ERC20 Token Assumptions** — *Medium if non-compliant.* Assumes the token implements `ERC20Burnable` (satisfied by `SweepToken`).
8. **No Upgradeability** — *Informational (by design).* Contract is intentionally immutable.
9. **Renounce Ownership Disabled** — *None.* Intentionally disabled to prevent permanently locking vaults.
10. **Gas Optimization (Vault Loops)** — *None.* Fixed loop over 5 vaults is gas-safe.
11. **Route Bitmap Logic** — *Low.* Any future enum updates must also update the `ROUTES` bitmap constant.
12. **Guardian / Owner Pause Scope** — *Informational (by design).* Documented role separation.
13. **No Direct User Emergency Withdraw** — *Informational (by design).* Withdrawals are timelocked owner operations.
14. **Fee-on-Transfer Handling** — *Low.* `deposit` measures actual received balance; internal vault transfers assume standard non-fee ERC20 (`SWEEP` has zero transfer fee).
15. **Reentrancy in `deposit`** — *Low (standard ERC20).* `deposit` uses `SafeERC20.safeTransferFrom` and is restricted to `onlyGuardianOrOwner`.
16. **Input Validation for `Vault` and `Target` Enums** — *Medium (reported by AI).* Note that Solidity `0.8.x` automatically reverts at ABI decoding time on out-of-range enum inputs.
17. **Unbounded `recorded` Mapping** — *Low.* Operation references (`bytes32`) are stored permanently to guarantee no operation can ever be replayed.

---

## Conclusion
ChainGPT concluded that `SweepLedger` is **generally well-structured** and follows good practices for role separation and event emission, with no Critical or High security vulnerabilities identified.

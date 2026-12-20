# Sweep Smart Contract Security Reviews & Audits

This directory contains security audit reports and supplementary AI-assisted source reviews for Sweep's verified BNB Smart Chain (Chain ID `56`) smart contracts.

| Contract | BSC Mainnet Address | Provider | Review Type | Critical / High | Report |
|---|---|---|---|---|---|
| **SweepToken (`SWEEP`)** | `0xB8d5D2A067f8d086ddDd0e0Ae00d0002b8eCbD24` | ChainGPT Smart Contract Auditor | Full Audit (PDF) | Pending | *In progress — PDF will be added here upon completion* |
| **SweepVault** (Users, Market Pool, Reward, Referral, Burn) | `0xa5a3FD60847E90777F7C202B251547f5f2b4E1E1` (identical bytecode across all 5 vaults) | ChainGPT Smart Contract Auditor | AI-Assisted Quick Review | **0 / 0** | [SweepVault-ChainGPT-Quick-Review.md](./SweepVault-ChainGPT-Quick-Review.md) |
| **SweepLedger** | `0xac7B04Edcca4E9cB64118668e5A661dfbbda981F` | ChainGPT Smart Contract Auditor | AI-Assisted Quick Review | **0 / 0** | [SweepLedger-ChainGPT-Quick-Review.md](./SweepLedger-ChainGPT-Quick-Review.md) |

> **Note:** Quick Reviews are supplementary AI-assisted source reviews conducted via ChainGPT Smart Contract Auditor (not formal verification or independent manual audits). The primary formal ChainGPT Full Audit PDF for `SweepToken` will be published directly in this directory once generated.

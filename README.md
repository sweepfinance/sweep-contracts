# Sweep Contracts

Sweep is a decentralized prediction market platform with Sweep Social and on-chain games, deployed on **BNB Smart Chain (BSC)**.

This repository contains the source code of Sweep's smart contracts on **BNB Smart Chain Mainnet** (Chain ID: 56): **SweepToken (SWEEP)**, **SweepLedger** and **SweepVault**.

## Technology Stack

- **Blockchain**: BNB Smart Chain (BSC)
- **Smart Contracts**: Solidity 0.8.38
- **Libraries**: OpenZeppelin Contracts 5.6.1 (ERC20, ERC20Burnable, ERC20Pausable, ERC20Permit, Ownable2Step, SafeERC20, TimelockController)
- **Development**: Foundry (forge-std), Node.js 22, pnpm

## Supported Networks

| Network | Chain ID | RPC Endpoint | Block Explorer |
|---------|----------|--------------|----------------|
| BNB Smart Chain Mainnet | 56 | https://bsc-dataseed.bnbchain.org | https://bscscan.com |
| BNB Smart Chain Testnet | 97 | https://bsc-testnet-dataseed.bnbchain.org | https://testnet.bscscan.com |

## Contract Addresses

Deployed on **BNB Smart Chain Mainnet** (Chain ID: 56):

| Contract | Address | Explorer |
|----------|---------|----------|
| SweepToken (SWEEP) | `0xB8d5D2A067f8d086ddDd0e0Ae00d0002b8eCbD24` | [BscScan](https://bscscan.com/address/0xB8d5D2A067f8d086ddDd0e0Ae00d0002b8eCbD24) |
| SweepLedger | `0xac7B04Edcca4E9cB64118668e5A661dfbbda981F` | [BscScan](https://bscscan.com/address/0xac7B04Edcca4E9cB64118668e5A661dfbbda981F) |
| SweepVault (Users) | `0xa5a3FD60847E90777F7C202B251547f5f2b4E1E1` | [BscScan](https://bscscan.com/address/0xa5a3FD60847E90777F7C202B251547f5f2b4E1E1) |
| SweepVault (Game) | `0x2149c2Df97cd8951Ad7ace49d464458fF9112F6d` | [BscScan](https://bscscan.com/address/0x2149c2Df97cd8951Ad7ace49d464458fF9112F6d) |
| SweepVault (Reward) | `0xE4AFf6D8f992FBe8d66FFb8D0caa63060b77975a` | [BscScan](https://bscscan.com/address/0xE4AFf6D8f992FBe8d66FFb8D0caa63060b77975a) |
| SweepVault (Referral) | `0x470Ac1641c5FeD465590e6fE36f0EE5f4576ee54` | [BscScan](https://bscscan.com/address/0x470Ac1641c5FeD465590e6fE36f0EE5f4576ee54) |
| SweepVault (Burn) | `0x3319c60198F1D968E3c9AED4b0d1DFbDACe32957` | [BscScan](https://bscscan.com/address/0x3319c60198F1D968E3c9AED4b0d1DFbDACe32957) |
| TimelockController (owner) | `0xAC44543A4b71D59517598394d6cd5bF92512FE07` | [BscScan](https://bscscan.com/address/0xAC44543A4b71D59517598394d6cd5bF92512FE07) |

The five SweepVault contracts are deployed by the SweepLedger constructor. Network and address configuration is also provided in [`bnbconfig.json`](bnbconfig.json).

## Features

- **Sweep Social**: every post can become a market, where users take Like or Dislike positions on how the community will react.
- **Prediction Markets**: markets across Crypto, Sports, Economy, Culture and Politics.
- **On-Chain Games**: fast-paced games such as Up/Down and Rugs.
- **SWEEP Token (BEP-20)**: a non-upgradeable BEP-20 token with a fixed supply of 999,666,333 SWEEP, no mint function and no transfer tax; burned SWEEP is permanently removed from the supply.
- **On-Chain Vault Ledger**: SweepLedger records every fee-bearing action in Sweep's games and moves SWEEP between five keyless SweepVault contracts (Users, Game, Reward, Referral, Burn), so every movement is visible on BscScan.
- **Role Separation with Timelock**: the Safe (guardian) can pause immediately, while fund withdrawals, unpausing and role changes go through the TimelockController with a 48-hour delay.

## Contracts

Sweep's BSC contracts:

- **SweepToken (SWEEP):** fixed-supply BEP20. 999,666,333 SWEEP are minted to the Safe at deployment; there is no later
  mint and no transfer tax. SWEEP destroyed with `burn` / `burnFrom` is removed from the supply. Supports `permit`
  (EIP-2612). `pause` stops every transfer and burn; `setBlacklisted` stops an address from sending, receiving,
  burning and using `transferFrom`. The owner can give up its powers permanently with `renounceOwnership`; this also
  clears the guardian and is not allowed while the token is paused. Note: pausing the token, or blacklisting the ledger
  address, also stops burns, deposits and withdrawals in the ledger.
- **SweepLedger:** the on-chain record of every fee-bearing action in Sweep's games and the only contract that can move
  SWEEP between the vaults.
- **SweepVault:** one keyless contract per vault (Users, Game, Reward, Referral, Burn), deployed by the ledger. It holds
  real SWEEP; only the ledger can make it transfer or burn.

### Roles (for the CertiK centralization note)

| Role | Address | Delay | Powers |
| --- | --- | --- | --- |
| guardian | Safe (multisig) | none | Token `pause`; ledger `pauseVault` and `deposit` |
| owner | TimelockController (the Safe proposes and executes, no admin) | 48 hours | Token `unpause`, `setBlacklisted`, `setGuardian`; ledger `withdraw`, `unpauseVault`, `setRelayer`, `setGuardian`, `allocateExcess`, `setBurnCapPerHour` |
| relayer | Backend hot wallet | none | `moveBatch` only |

In an emergency the Safe stops everything immediately. Any action that moves funds out, lifts a pause or changes a
role is visible on-chain 48 hours before it takes effect. A new owner accepts in a second step.

## Setup

Requirements: [Foundry](https://getfoundry.sh) 1.7.1, Node 22, pnpm.

```bash
foundryup --install v1.7.1      # or: foundryup (latest stable)
pnpm install                    # OpenZeppelin 5.6.1
forge install foundry-rs/forge-std   # lib/forge-std (git submodule)
cp .env.example .env
forge test
```

| Command | What it does |
| --- | --- |
| `pnpm test` | Unit, fuzz and invariant tests |
| `pnpm test:ci` | Longer fuzz/invariant runs (10k / 1k) |
| `pnpm gas` | Gas report |
| `pnpm coverage` | Coverage summary |
| `pnpm abi` | `abi/SweepLedger.json`, `abi/SweepVault.json`, `abi/SweepToken.json` (for the backend) |

## Contract

One ledger, five vaults: `Users`, `Game`, `Reward`, `Referral`, `Burn`. Each vault is its own SweepVault address that holds
real SWEEP (`vaultAddress(vault)` / `vaultAddresses()`), deployed by the ledger's constructor. Every move is a real ERC-20
transfer from one vault address to another, so vault balances and every movement are visible on BscScan as token
transfers. A vault has no key, no owner and no other function: only the ledger can make it transfer or burn. The ledger
address itself holds no SWEEP.

| Function | Caller | What it does |
| --- | --- | --- |
| `moveBatch(firstSeq, moves[])` | relayer | Moves SWEEP between vaults along allowed routes, and burns from the Burn vault |
| `deposit(vault, amount)` | guardian | Funds a vault from the Safe straight to the vault address (`approve` the ledger first) |
| `pauseVault(vault)` | guardian | Stops all outflow from a vault immediately |
| `withdraw(vault, to, amount)` | owner (timelock) | Moves SWEEP out of a vault (swaps, emergencies, an approved large burn) |
| `unpauseVault(vault)` | owner (timelock) | Reopens a vault |
| `setRelayer(addr)` / `setGuardian(addr)` | owner (timelock) | Changes the relayer / guardian address |
| `allocateExcess(vault)` | owner (timelock) | Moves SWEEP sent to the ledger address itself into a vault (SWEEP sent to a vault address already counts for that vault) |
| `setBurnCapPerHour(cap)` | owner (timelock) | Changes the relayer's hourly burn cap (0 = burning disabled) |

The owner is the timelock. Ownership transfer takes two steps (`transferOwnership` + `acceptOwnership`), and
`renounceOwnership` is disabled. The contract is not upgradeable.

### Allowed routes

| From | To |
| --- | --- |
| Users | Game, Reward, Referral, Burn |
| Game | Users, Reward, Referral, Burn |
| Reward | Users |
| Referral | Users |
| Burn | Users (market void refund), burned (`Burned`) |

The relayer cannot send SWEEP from the contract to any address; its only way out is burning from the Burn vault (the
token's `burn`, which lowers the total supply permanently). Even with a stolen relayer key, no SWEEP can reach anyone's
wallet.

### Rules

- **Sequence:** every move consumes one `seq`. `firstSeq` must equal `nextSeq` exactly; gaps and replays revert.
- **One operation, once:** every move carries its operation's `ref` (all moves of one operation share it and
  travel together in one batch). The ledger records each `ref`; a later batch carrying an already-recorded `ref`
  reverts as a whole (`AlreadyRecorded`), so an operation can never be written or paid twice, whoever sends it.
- **Batch:** if any move is invalid (route, paused vault, insufficient balance), the whole batch reverts and the backend
  queue stops. This is why a fee split is atomic within one batch.
- **Hourly burn cap:** in any 60 minutes (a rolling window, not clock hours) the relayer can burn at most
  `burnCapPerHour` SWEEP. The window is tracked in 5-minute slots: the current slot plus the previous 12, so a burn
  counts for 60 to 65 minutes. The amount that can be burned right now is `burnCapPerHour - burnedInWindow()`. A batch
  that would exceed it reverts entirely (`BurnCapExceeded`). The cap is set at deployment and can only be changed by
  the timelock (48 hours). Even with a stolen relayer key, at most one hour's cap can be burned; the Safe stops the
  vaults immediately with `pauseVault` and replaces the address with `setRelayer`. The backend also applies its own burn
  limit (a burn above it waits for staff approval).
- **Pause:** the relayer cannot take anything out of a paused vault; inflow to it continues (the game does not stop).
  The Safe's `withdraw` also works on a paused vault.
- **Amounts:** the contract knows nothing about percentages. The backend computes fee rates and shares; every share is
  a separate move.

### Move fields

`Move { from, to, amount, kind, ref, data }`. `kind`, `ref` and `data` mean nothing to the contract; they are written
as-is to the `Moved` event:

- `kind`: action type, defined by the backend (e.g. 1 market buy, 2 market sell, 3 Rugs bet, 4 Rugs cashout,
  5 swap fee, 6 withdraw fee, 7 market result, 8 market void, 9 epoch reward, 10 epoch burn)
- `ref`: reference to the outbox row (e.g. `keccak256(idempotency_key)`)
- `data`: a UTF-8 JSON note (readable on BscScan or with `cast to-utf8`): fee rate, shares, USDT value, rate, masked
  player id, `seed_hash`, merkle root

The merkle root is not verified on-chain; it is recorded so the distribution can prove who received what.

## Tests

- `test/unit`: every function, permission, the route table, seq, burn, pause, market void and epoch.
- `test/unit/SweepVault.t.sol`: vault addresses, only the ledger can move or burn, moves and burns are real token
  transfers, a burn pending in a batch is never spent twice.
- `test/unit/Gas.t.sol`: gas of a market buy, ten buys in one tx, an epoch with a burn, and the deploy.
- `test/invariant`: random sequences of trades, epochs, deposits, withdrawals, pauses and unauthorized attempts,
  checking that the vaults equal the vault addresses' token balances, in − out − burned = vaults, only the Burn vault is ever burned, seq has
  no gaps, no unauthorized call ever succeeds, roles never change, and no 60 minutes ever burn more than the cap.

## Deploy

```bash
source .env
forge script script/Deploy.s.sol --rpc-url bsc_testnet --broadcast --verify --account <keystore>
```

The script deploys TimelockController, SweepToken (supply to the Safe) and SweepLedger (which deploys the five SweepVault contracts), in that order. BSC testnet
first, then the external audit, then mainnet. Go-live order: deploy → the Safe funds the vaults → turn on
`ledger_onchain_enabled` in the backend → check the first transactions on BscScan.

## Local chain

To connect the backend to a local BSC stand-in (chain id 97, anvil):

```bash
# in sweep-backend
docker compose -f docker-compose.dev.yml up -d anvil
# in sweep-contracts
pnpm deploy:local
```

`deploy:local` sets up the timelock (60 second delay), the token and the ledger, funds the Users and Game vaults with
1,000,000 SWEEP each from the account standing in for the Safe, and finally prints the lines to paste into the
backend `.env`. On an empty chain the addresses are the same every time. It uses anvil's default accounts: #0 deployer,
#1 Safe, #2 relayer (`RELAYER_PRIVATE_KEY`). These keys are public test keys; never use them on a real network.
The relayer that writes to the chain is a separate backend process: `pnpm start:onchain` (sweep-backend). Several
replicas can run; only one sends at a time.

Chain state is kept in the `anvil_data` volume and survives restarts. To start from scratch:
`docker compose -f docker-compose.dev.yml rm -sf anvil && docker volume rm sweep-data-service-backend-dev_anvil_data`.

To move time forward (hourly burn cap, 60 second timelock):

```bash
cast rpc evm_increaseTime 3600 && cast rpc evm_mine
```

## Open items

- Safe signers and threshold; external auditor (CertiK or similar).
- The `BURN_CAP_PER_HOUR` value (above the hourly epoch burn, with a reasonable margin). Relayer transaction
  monitoring alerts are implemented in the backend.

## Repository Structure

```
sweep-contracts/
├── src/
│   ├── SweepToken.sol              # SWEEP BEP-20 token
│   ├── SweepLedger.sol             # On-chain vault ledger
│   └── SweepVault.sol              # Keyless vault contract (one per vault)
├── abi/                            # Exported ABIs (SweepToken, SweepLedger, SweepVault)
├── script/
│   ├── Deploy.s.sol                # Deploys TimelockController, SweepToken and SweepLedger on BNB Smart Chain
│   └── DeployLocal.s.sol           # Local development deploy (anvil)
├── scripts/export-abi.mjs          # Copies ABIs from out/ into abi/
├── test/
│   ├── unit/                       # Unit, fuzz and gas tests
│   ├── invariant/                  # Invariant tests
│   └── mocks/
├── foundry.toml                    # Foundry config (solc 0.8.38, BNB Smart Chain RPC endpoints, chain ID 56)
├── bnbconfig.json                  # BNB Smart Chain Mainnet network and contract configuration
├── .env.example                    # Environment template (placeholder values only)
└── README.md
```

## Build & Test

Requirements: [Foundry](https://getfoundry.sh), Node 22 and pnpm.

```bash
pnpm install                              # OpenZeppelin Contracts 5.6.1
forge install foundry-rs/forge-std        # lib/forge-std
cp .env.example .env

forge build                               # Compile with Solidity 0.8.38
forge test                                # Unit, fuzz and invariant tests
```

## Deployment on BNB Smart Chain

```bash
source .env
forge script script/Deploy.s.sol --rpc-url bsc --broadcast --verify --account <keystore>
```

The script deploys TimelockController, SweepToken (supply to the Safe) and SweepLedger (which deploys the five SweepVault contracts), in that order, on BNB Smart Chain.

## Official Links

- Website: https://sweep.finance
- Documentation / Whitepaper: https://docs.sweep.finance
- X (Twitter): https://x.com/SweepGlobal
- Telegram: https://t.me/SweepGlobal_Chat
- Discord: https://discord.gg/sweepglobal
- Instagram: https://instagram.com/sweepglobal

## License

All contracts are marked `SPDX-License-Identifier: UNLICENSED`. The source code is published for transparency and verification and is © Sweep. All rights reserved. See [LICENSE](LICENSE).

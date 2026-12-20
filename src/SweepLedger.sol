// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {SweepVault} from "./SweepVault.sol";

/// @title SweepLedger
/// @notice On-chain ledger for every fee-bearing action in Sweep games. Each of the five vaults is its own keyless
///         SweepVault address holding real SWEEP, so every move is a real token transfer between vault addresses. The
///         relayer can move SWEEP between vaults along a fixed set of allowed routes and burn SWEEP held in the Burn
///         vault (via the token's `burn`, reducing total supply). Burns are capped per rolling hour
///         (`burnCapPerHour`), so a leaked relayer key can destroy at most one hour's cap before the guardian pauses
///         the vaults. Only this contract can make a vault transfer or burn.
/// @dev Roles:
///      - owner (a TimelockController controlled by the Safe): withdraw, unpause, setRelayer, setGuardian,
///        setBurnCapPerHour, allocateExcess. Ownership transfer is two-step.
///      - guardian (the Safe, no delay): deposit and pauseVault, so funding and emergency stops are immediate.
///      - relayer (backend hot wallet): moveBatch only.
///      Not upgradeable. A new version is deployed as a new contract and the owner moves the balances.
contract SweepLedger is Ownable2Step {
    using SafeERC20 for IERC20;

    /// @notice The five vaults; each one is a SweepVault address (`vaultAddress`).
    enum Vault {
        Users,
        Game,
        Reward,
        Referral,
        Burn
    }

    /// @notice Destination of a move: one of the five vaults, or `Burned` (tokens are destroyed, total supply drops).
    enum Target {
        Users,
        Game,
        Reward,
        Referral,
        Burn,
        Burned
    }

    /// @notice A single move submitted by the relayer. `kind`, `ref` and `data` are opaque to the contract and are
    ///         emitted as-is (action type, outbox reference, fee note / seed hash / merkle root).
    struct Move {
        Vault from;
        Target to;
        uint256 amount;
        uint8 kind;
        bytes32 ref;
        bytes data;
    }

    uint256 internal constant VAULT_COUNT = 5;

    /// @dev Burn cap window: the current 5-minute slot plus the 12 before it. Any 60-minute interval touches at most
    ///      13 slots, so capping the window caps every rolling 60 minutes.
    uint256 internal constant BURN_SLOT = 5 minutes;
    uint256 internal constant BURN_SLOTS = 13;

    /// @dev Allowed routes as a bitmap, bit index = from * 8 + to.
    ///      Users    -> Game, Reward, Referral, Burn
    ///      Game     -> Users, Reward, Referral, Burn
    ///      Reward   -> Users
    ///      Referral -> Users
    ///      Burn     -> Users (market void refund), Burned
    uint256 internal constant ROUTES = (uint256(0x1E) << 0) // Users:    0b0001_1110
        | (uint256(0x1D) << 8) // Game:     0b0001_1101
        | (uint256(0x01) << 16) // Reward:   0b0000_0001
        | (uint256(0x01) << 24) // Referral: 0b0000_0001
        | (uint256(0x21) << 32); // Burn:     0b0010_0001

    /// @notice SWEEP. Must implement ERC20Burnable; burns go through `burn`.
    IERC20 public immutable token;

    address public relayer;
    address public guardian;
    /// @notice Next sequence number to be accepted. The first move is 1.
    uint64 public nextSeq = 1;
    /// @notice Maximum SWEEP the relayer may burn within any 60 minutes (rolling, not per clock hour).
    uint256 public burnCapPerHour;
    /// @dev Slot index (`block.timestamp / BURN_SLOT`) of the latest relayer burn.
    uint256 internal _lastBurnSlot;
    /// @dev Sum of `_burnedInSlot`, i.e. the burns inside the window as of `_lastBurnSlot`.
    uint256 internal _burnedInWindow;
    /// @dev Ring buffer of burns per slot, index = slot % BURN_SLOTS.
    uint256[BURN_SLOTS] internal _burnedInSlot;
    /// @notice Operation references already written. All moves of one operation share its `ref` and travel together
    ///         in one batch; the same `ref` in any later batch reverts the whole batch, so no operation can ever be
    ///         recorded (and paid) twice.
    mapping(bytes32 ref => bool) public recorded;

    SweepVault[VAULT_COUNT] internal _vaults;
    bool[VAULT_COUNT] internal _paused;

    event Moved(
        uint64 indexed seq, Vault indexed from, Target indexed to, uint256 amount, uint8 kind, bytes32 ref, bytes data
    );
    event Deposited(Vault indexed vault, address indexed from, uint256 amount);
    event Withdrawn(Vault indexed vault, address indexed to, uint256 amount);
    event ExcessAllocated(Vault indexed vault, uint256 amount);
    event VaultPaused(Vault indexed vault, address indexed by);
    event VaultUnpaused(Vault indexed vault);
    event RelayerChanged(address indexed previous, address indexed current);
    event GuardianChanged(address indexed previous, address indexed current);
    event BurnCapChanged(uint256 previous, uint256 current);

    error NotRelayer();
    error NotGuardianOrOwner();
    error ZeroAddress();
    error ZeroAmount();
    error EmptyBatch();
    error WrongSeq(uint64 expected, uint64 given);
    error RouteNotAllowed(Vault from, Target to);
    error VaultIsPaused(Vault vault);
    error InsufficientVault(Vault vault, uint256 balance, uint256 needed);
    error NothingToAllocate();
    error RenounceDisabled();
    error BurnCapExceeded(uint256 cap, uint256 alreadyBurned, uint256 requested);
    error EmptyRef();
    error AlreadyRecorded(bytes32 ref);

    modifier onlyRelayer() {
        if (msg.sender != relayer) revert NotRelayer();
        _;
    }

    modifier onlyGuardianOrOwner() {
        if (msg.sender != guardian && msg.sender != owner()) revert NotGuardianOrOwner();
        _;
    }

    /// @param token_ SWEEP (BEP20, burnable)
    /// @param owner_ Admin owner, expected to be a TimelockController controlled by the Safe
    /// @param guardian_ Safe address allowed to deposit and pause without delay
    /// @param relayer_ Backend sender address
    /// @param burnCapPerHour_ Initial hourly burn cap
    constructor(IERC20 token_, address owner_, address guardian_, address relayer_, uint256 burnCapPerHour_)
        Ownable(owner_)
    {
        if (address(token_) == address(0) || guardian_ == address(0) || relayer_ == address(0)) {
            revert ZeroAddress();
        }
        token = token_;
        for (uint256 i; i < VAULT_COUNT; ++i) {
            _vaults[i] = new SweepVault(token_);
        }
        guardian = guardian_;
        relayer = relayer_;
        burnCapPerHour = burnCapPerHour_;
        emit GuardianChanged(address(0), guardian_);
        emit RelayerChanged(address(0), relayer_);
        emit BurnCapChanged(0, burnCapPerHour_);
    }

    // ---------------------------------------------------------------------
    // Relayer
    // ---------------------------------------------------------------------

    /// @notice Applies a batch of sequenced moves. `firstSeq` must equal `nextSeq`; each move consumes one seq.
    /// @dev If any move is invalid (route, paused vault, insufficient balance, an operation `ref` that was already
    ///      recorded) the whole batch reverts and the backend queue stops. Moves of one operation must be adjacent. A batch that would exceed the hourly burn cap reverts as a whole as well.
    ///      Checks-effects-interactions: `nextSeq`, the recorded refs and the burn cap are written before any transfer. The only
    ///      external calls are to this ledger's own vaults and, through them, to SWEEP. Burns in the batch are
    ///      executed at the end with a single `burn` from the Burn vault.
    function moveBatch(uint64 firstSeq, Move[] calldata moves) external onlyRelayer {
        uint256 n = moves.length;
        if (n == 0) revert EmptyBatch();
        uint64 seq = nextSeq;
        if (firstSeq != seq) revert WrongSeq(seq, firstSeq);
        // A batch cannot hold anywhere near 2^64 moves (calldata and block gas bound it).
        // forge-lint: disable-next-line(unsafe-typecast)
        nextSeq = seq + uint64(n);

        uint256 burnTotal = 0;
        bytes32 previous = bytes32(0);
        for (uint256 i; i < n; ++i) {
            Move calldata m = moves[i];
            if (m.to == Target.Burned) burnTotal += m.amount;
            if (m.ref == bytes32(0)) revert EmptyRef();
            if (m.ref != previous) {
                if (recorded[m.ref]) revert AlreadyRecorded(m.ref);
                recorded[m.ref] = true;
                previous = m.ref;
            }
        }
        if (burnTotal != 0) _consumeBurnCap(burnTotal);

        uint256 toBurn = 0;
        for (uint256 i; i < n; ++i) {
            toBurn += _move(seq, moves[i], toBurn);
            unchecked {
                ++seq;
            }
        }

        if (toBurn != 0) _vaults[uint256(Vault.Burn)].burn(toBurn);
    }

    /// @dev Drops the slots that left the window, then checks and records `amount` in the current slot.
    ///      Uses `block.timestamp` at 5-minute granularity. A block producer can shift the timestamp by a few seconds,
    ///      which at most moves a burn into the adjacent slot; the cap still holds for the window.
    function _consumeBurnCap(uint256 amount) internal {
        uint256 slot = block.timestamp / BURN_SLOT;
        uint256 last = _lastBurnSlot;
        uint256 used = _burnedInWindow;
        // The buffer always sums to `used`, so there is nothing to drop while it is zero.
        if (used != 0) {
            uint256 n = _min(slot - last, BURN_SLOTS);
            // slither-disable-next-line timestamp
            for (uint256 i = 1; i <= n; ++i) {
                // slither-disable-next-line weak-prng
                uint256 idx = (last + i) % BURN_SLOTS;
                uint256 old = _burnedInSlot[idx];
                if (old != 0) {
                    used -= old;
                    _burnedInSlot[idx] = 0;
                }
            }
        }
        uint256 cap = burnCapPerHour;
        if (used + amount > cap) revert BurnCapExceeded(cap, used, amount);
        // slither-disable-next-line weak-prng
        _burnedInSlot[slot % BURN_SLOTS] += amount;
        _burnedInWindow = used + amount;
        _lastBurnSlot = slot;
    }

    /// @param pendingBurn SWEEP already set aside for burning earlier in this batch (still held by the Burn vault)
    /// @return burned Amount to burn for this move (0 unless the target is `Burned`)
    function _move(uint64 seq, Move calldata m, uint256 pendingBurn) internal returns (uint256 burned) {
        if (m.amount == 0) revert ZeroAmount();
        if (!isRouteAllowed(m.from, m.to)) revert RouteNotAllowed(m.from, m.to);

        uint256 fromIdx = uint256(m.from);
        if (_paused[fromIdx]) revert VaultIsPaused(m.from);

        SweepVault from = _vaults[fromIdx];
        // slither-disable-next-line calls-loop
        uint256 bal = token.balanceOf(address(from));
        if (m.from == Vault.Burn) bal -= pendingBurn;
        if (bal < m.amount) revert InsufficientVault(m.from, bal, m.amount);

        emit Moved(seq, m.from, m.to, m.amount, m.kind, m.ref, m.data);
        if (m.to == Target.Burned) {
            burned = m.amount;
        } else {
            // slither-disable-next-line calls-loop
            from.send(address(_vaults[uint256(m.to)]), m.amount);
        }
    }

    // ---------------------------------------------------------------------
    // Guardian (Safe, no delay)
    // ---------------------------------------------------------------------

    /// @notice Funds a vault from the caller: SWEEP goes straight to the vault address. The caller must `approve` this
    ///         contract first.
    /// @dev Reports the amount actually received, so a fee-on-transfer token cannot overstate a deposit.
    function deposit(Vault vault, uint256 amount) external onlyGuardianOrOwner {
        if (amount == 0) revert ZeroAmount();
        address target = address(_vaults[uint256(vault)]);
        uint256 before = token.balanceOf(target);
        token.safeTransferFrom(msg.sender, target, amount);
        emit Deposited(vault, msg.sender, token.balanceOf(target) - before);
    }

    /// @notice Pauses a vault: the relayer can no longer move anything out of it. Inflows continue.
    function pauseVault(Vault vault) external onlyGuardianOrOwner {
        _paused[uint256(vault)] = true;
        emit VaultPaused(vault, msg.sender);
    }

    // ---------------------------------------------------------------------
    // Owner (timelock)
    // ---------------------------------------------------------------------

    /// @notice Sends SWEEP out of a vault (swap liquidity, emergency recovery, approved large burn).
    /// @dev Works on paused vaults so the owner can recover funds during an incident.
    function withdraw(Vault vault, address to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        SweepVault from = _vaults[uint256(vault)];
        uint256 bal = token.balanceOf(address(from));
        if (bal < amount) revert InsufficientVault(vault, bal, amount);
        emit Withdrawn(vault, to, amount);
        from.send(to, amount);
    }

    /// @notice Moves SWEEP that was sent to the ledger address itself (instead of a vault) into a vault. SWEEP sent to a
    ///         vault address directly needs nothing: it is already part of that vault.
    function allocateExcess(Vault vault) external onlyOwner {
        uint256 excess = unallocated();
        // slither-disable-next-line incorrect-equality
        if (excess == 0) revert NothingToAllocate();
        emit ExcessAllocated(vault, excess);
        token.safeTransfer(address(_vaults[uint256(vault)]), excess);
    }

    function unpauseVault(Vault vault) external onlyOwner {
        _paused[uint256(vault)] = false;
        emit VaultUnpaused(vault);
    }

    function setRelayer(address relayer_) external onlyOwner {
        if (relayer_ == address(0)) revert ZeroAddress();
        emit RelayerChanged(relayer, relayer_);
        relayer = relayer_;
    }

    /// @notice Sets the hourly burn cap. 0 stops relayer burns entirely; other moves are unaffected.
    function setBurnCapPerHour(uint256 cap) external onlyOwner {
        emit BurnCapChanged(burnCapPerHour, cap);
        burnCapPerHour = cap;
    }

    function setGuardian(address guardian_) external onlyOwner {
        if (guardian_ == address(0)) revert ZeroAddress();
        emit GuardianChanged(guardian, guardian_);
        guardian = guardian_;
    }

    /// @dev Renouncing would lock the vaults forever, so it is disabled.
    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /// @notice SWEEP held by a vault (its token balance).
    function balanceOf(Vault vault) public view returns (uint256) {
        // slither-disable-next-line calls-loop
        return token.balanceOf(address(_vaults[uint256(vault)]));
    }

    function balances() external view returns (uint256[VAULT_COUNT] memory result) {
        for (uint256 i; i < VAULT_COUNT; ++i) {
            result[i] = balanceOf(Vault(i));
        }
    }

    /// @notice Address of a vault's SweepVault contract.
    function vaultAddress(Vault vault) external view returns (address) {
        return address(_vaults[uint256(vault)]);
    }

    function vaultAddresses() external view returns (address[VAULT_COUNT] memory result) {
        for (uint256 i; i < VAULT_COUNT; ++i) {
            result[i] = address(_vaults[i]);
        }
    }

    function isPaused(Vault vault) external view returns (bool) {
        return _paused[uint256(vault)];
    }

    function totalInVaults() public view returns (uint256 total) {
        for (uint256 i; i < VAULT_COUNT; ++i) {
            total += balanceOf(Vault(i));
        }
    }

    /// @notice SWEEP held by the ledger address itself, outside every vault.
    function unallocated() public view returns (uint256) {
        return token.balanceOf(address(this));
    }

    function isRouteAllowed(Vault from, Target to) public pure returns (bool) {
        return (ROUTES >> (uint256(from) * 8 + uint256(to))) & 1 == 1;
    }

    /// @notice SWEEP burned by the relayer within the current window (this 5-minute slot and the 12 before it).
    ///         The relayer can burn `burnCapPerHour - burnedInWindow()` right now.
    function burnedInWindow() external view returns (uint256 used) {
        uint256 last = _lastBurnSlot;
        uint256 n = _min(block.timestamp / BURN_SLOT - last, BURN_SLOTS);
        used = _burnedInWindow;
        // slither-disable-next-line timestamp
        for (uint256 i = 1; i <= n; ++i) {
            // slither-disable-next-line weak-prng
            used -= _burnedInSlot[(last + i) % BURN_SLOTS];
        }
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        // slither-disable-next-line timestamp
        return a < b ? a : b;
    }
}

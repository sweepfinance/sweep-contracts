// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {ERC20Pausable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Pausable.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @title SweepToken (SWEEP)
/// @notice SWEEP on BNB Smart Chain. Fixed supply minted once at deployment: no mint function, no transfer tax.
///         Burned tokens are permanently removed from total supply.
/// @dev Roles:
///      - owner (a TimelockController controlled by the Safe): unpause, blacklist, setGuardian. Ownership transfer
///        is two-step, and the owner may renounce to make the token fully permissionless.
///      - guardian (the Safe, no delay): pause only, for an immediate emergency stop.
contract SweepToken is ERC20, ERC20Burnable, ERC20Pausable, ERC20Permit, Ownable2Step {
    /// @notice 999,666,333 SWEEP (18 decimals).
    uint256 public constant TOTAL_SUPPLY = 999_666_333e18;

    address public guardian;

    /// @notice A blacklisted address cannot send, receive, burn, or move tokens on behalf of others.
    mapping(address account => bool) public isBlacklisted;

    event BlacklistUpdated(address indexed account, bool blacklisted);
    event GuardianChanged(address indexed previous, address indexed current);

    error ZeroAddress();
    error Blacklisted(address account);
    error NotGuardianOrOwner();
    error RenounceWhilePaused();

    /// @param treasury Receives the entire supply
    /// @param owner_ Admin owner, expected to be a TimelockController controlled by the Safe
    /// @param guardian_ Safe address allowed to pause without delay
    constructor(address treasury, address owner_, address guardian_)
        ERC20("SWEEP", "SWEEP")
        ERC20Permit("SWEEP")
        Ownable(owner_)
    {
        if (treasury == address(0) || guardian_ == address(0)) revert ZeroAddress();
        guardian = guardian_;
        emit GuardianChanged(address(0), guardian_);
        _mint(treasury, TOTAL_SUPPLY);
    }

    /// @notice Stops all transfers and burns. Callable by the guardian (no delay) or the owner.
    function pause() external {
        if (msg.sender != guardian && msg.sender != owner()) revert NotGuardianOrOwner();
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function setBlacklisted(address account, bool blacklisted) external onlyOwner {
        if (account == address(0)) revert ZeroAddress();
        isBlacklisted[account] = blacklisted;
        emit BlacklistUpdated(account, blacklisted);
    }

    function setGuardian(address guardian_) external onlyOwner {
        if (guardian_ == address(0)) revert ZeroAddress();
        emit GuardianChanged(guardian, guardian_);
        guardian = guardian_;
    }

    /// @notice Gives up ownership for good. The guardian is cleared too, so nobody can pause a token that nobody
    ///         can unpause. Reverts while paused, otherwise the token would stay frozen forever.
    function renounceOwnership() public override onlyOwner {
        if (paused()) revert RenounceWhilePaused();
        emit GuardianChanged(guardian, address(0));
        guardian = address(0);
        super.renounceOwnership();
    }

    /// @dev Every transfer, mint and burn passes through here. The pause check lives in ERC20Pausable.
    function _update(address from, address to, uint256 value) internal override(ERC20, ERC20Pausable) {
        if (isBlacklisted[from]) revert Blacklisted(from);
        if (isBlacklisted[to]) revert Blacklisted(to);
        address sender = _msgSender();
        if (isBlacklisted[sender]) revert Blacklisted(sender);
        super._update(from, to, value);
    }
}

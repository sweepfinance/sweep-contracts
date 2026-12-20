// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";

/// @title SweepVault
/// @notice One of the five SweepLedger vaults, as its own keyless address holding real SWEEP. Every move between vaults
///         is a real token transfer between vault addresses, visible on any explorer.
/// @dev Deployed by SweepLedger in its constructor. Only that ledger can move tokens out of the vault or burn them; there
///      is no owner, no upgrade and no other entry point. SWEEP sent to a vault directly simply adds to its balance.
contract SweepVault {
    using SafeERC20 for IERC20;

    IERC20 public immutable token;
    address public immutable ledger;

    error NotLedger();

    constructor(IERC20 token_) {
        token = token_;
        ledger = msg.sender;
    }

    modifier onlyLedger() {
        if (msg.sender != ledger) revert NotLedger();
        _;
    }

    /// @notice Sends SWEEP from this vault to another vault or, for a timelock withdrawal, out of the ledger.
    function send(address to, uint256 amount) external onlyLedger {
        token.safeTransfer(to, amount);
    }

    /// @notice Burns SWEEP held by this vault; the token's total supply drops.
    function burn(uint256 amount) external onlyLedger {
        ERC20Burnable(address(token)).burn(amount);
    }
}

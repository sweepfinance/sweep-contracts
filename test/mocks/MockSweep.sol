// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";

/// @dev Simple burnable BEP20 standing in for SWEEP in tests. Also tracks the total burned.
contract MockSweep is ERC20, ERC20Burnable {
    uint256 public burnedTotal;

    constructor() ERC20("SWEEP", "SWEEP") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (to == address(0)) burnedTotal += value;
    }
}

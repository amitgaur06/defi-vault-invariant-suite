// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {MockUSDC} from "./MockUSDC.sol";

/// @title StreamingVault
/// @notice Minimal ERC-4626-style vault with linear yield streaming and configurable virtual-share offset.
/// @dev Set `virtualSharesOffset = 0` to reproduce the classic first-depositor donation/share-inflation exploit;
///      set `virtualSharesOffset = 1e6` for hardened rounding protection.
contract StreamingVault {
    MockUSDC public immutable asset;
    uint256 public immutable virtualSharesOffset;
    uint256 public immutable virtualAssetsOffset;

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;

    uint256 public streamAmount;
    uint64 public streamStart;
    uint64 public streamEnd;

    error ZeroAmount();
    error InsufficientShares();

    constructor(MockUSDC _asset, uint256 _vShares, uint256 _vAssets) {
        asset = _asset;
        virtualSharesOffset = _vShares;
        virtualAssetsOffset = _vAssets;
    }

    function unaccruedYield() public view returns (uint256) {
        uint256 amt = streamAmount;
        if (amt == 0 || block.timestamp >= streamEnd) return 0;
        if (block.timestamp <= streamStart) return amt;
        uint256 elapsed = block.timestamp - streamStart;
        uint256 duration = streamEnd - streamStart;
        return amt - ((amt * elapsed) / duration);
    }

    function totalAssets() public view returns (uint256) {
        uint256 bal = asset.balanceOf(address(this));
        uint256 locked = unaccruedYield();
        return bal > locked ? bal - locked : 0;
    }

    function convertToShares(uint256 assets) public view returns (uint256) {
        return (assets * (totalSupply + virtualSharesOffset)) / (totalAssets() + virtualAssetsOffset);
    }

    function convertToAssets(uint256 shares) public view returns (uint256) {
        if (totalSupply + virtualSharesOffset == 0) return shares;
        return (shares * (totalAssets() + virtualAssetsOffset)) / (totalSupply + virtualSharesOffset);
    }

    function deposit(uint256 assets, address receiver) external returns (uint256 shares) {
        if (assets == 0) revert ZeroAmount();
        shares = totalSupply == 0 && virtualSharesOffset == 0
            ? assets
            : convertToShares(assets);
        asset.transferFrom(msg.sender, address(this), assets);
        totalSupply += shares;
        balanceOf[receiver] += shares;
    }

    function redeem(uint256 shares, address receiver) external returns (uint256 assets) {
        if (shares == 0) revert ZeroAmount();
        if (balanceOf[msg.sender] < shares) revert InsufficientShares();
        assets = convertToAssets(shares);
        balanceOf[msg.sender] -= shares;
        totalSupply -= shares;
        asset.transfer(receiver, assets);
    }

    function notifyYield(uint256 amount, uint64 duration) external {
        if (amount == 0 || duration == 0) revert ZeroAmount();
        uint256 leftover = unaccruedYield();
        asset.transferFrom(msg.sender, address(this), amount);
        streamAmount = leftover + amount;
        streamStart = uint64(block.timestamp);
        streamEnd = uint64(block.timestamp) + duration;
    }
}
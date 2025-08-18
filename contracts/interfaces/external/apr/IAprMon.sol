// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

/**
 * @title IAprMon
 * @dev Interface for aprMON vault contract (ERC4626 with staking)
 */
interface IAprMon {
    function deposit(uint256 assets, address receiver) external payable returns (uint256 shares);
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256 requestId);
    function redeem(uint256 requestId, address receiver) external;
    function claimableRedeemRequest(uint256 requestId, address controller) external view returns (uint256 shares);
    function asset() external view returns (address assetTokenAddress);
    function balanceOf(address account) external view returns (uint256);
} 
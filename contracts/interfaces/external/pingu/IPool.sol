// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title IPool
 * @dev Interface for the Pool contract on Pingu protocol
 */
interface IPool {
    // View functions
    function getDepositTaxBps(address asset, uint256 amount) external view returns (uint256);
    function getWithdrawalTaxBps(address asset, uint256 amount) external view returns (uint256);
    function getGlobalUPL(address asset) external view returns (int256);
    
    // Keeper functions
    function isKeeperWhitelisted(address keeper) external view returns (bool);
    function isKeeperYellowlisted(address keeper) external view returns (bool);
    
    // Pool actions
    function deposit(address asset, uint256 amount) external payable;
    function withdraw(address asset, uint256 amount) external;
    
    // Trader PnL management
    function creditTraderLoss(address user, address asset, string calldata market, uint256 amount) external;
    function debitTraderProfit(address user, address asset, string calldata market, uint256 amount) external;
    
    // Store contracts
    function assetStore() external view returns (address);
    function fundStore() external view returns (address);
    function poolStore() external view returns (address);
    function DS() external view returns (address);
} 
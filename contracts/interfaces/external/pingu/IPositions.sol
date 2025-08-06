// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title IPositions
 * @dev Interface for the Positions contract on Pingu protocol
 */
interface IPositions {
    // Position management
    function increasePosition(uint256 orderId, uint256 price, address keeper) external;
    function decreasePosition(uint256 orderId, uint256 price, address keeper) external;
    function closePositionWithoutProfit(address _asset, string calldata _market, bytes[] calldata priceUpdateData) external;
    
    // Margin management
    function addMargin(address asset, string calldata market, uint256 margin) external payable;
    function removeMargin(address asset, string calldata market, uint256 margin, bytes[] calldata priceUpdateData) external;
    
    // Fee management
    function creditFee(
        uint256 orderId, 
        address user, 
        address asset, 
        string calldata market, 
        uint256 fee, 
        bool isLiquidation, 
        address keeper
    ) external;
    
    // PnL calculation
    function getPnL(
        address asset,
        string calldata market,
        bool isLong,
        uint256 price,
        uint256 positionPrice,
        uint256 size,
        int256 fundingTracker
    ) external view returns (int256 pnl, int256 fundingFee);
    
    // Store contracts
    function positionStore() external view returns (address);
    function orderStore() external view returns (address);
    function fundStore() external view returns (address);
    function poolStore() external view returns (address);
    function assetStore() external view returns (address);
    function marketStore() external view returns (address);
    function riskStore() external view returns (address);
    function fundingStore() external view returns (address);
    function stakingStore() external view returns (address);
    
    // Related contracts
    function pool() external view returns (address);
    function funding() external view returns (address);
    function pyth() external view returns (address);
    function pythUpdater() external view returns (address);
    function DS() external view returns (address);
} 
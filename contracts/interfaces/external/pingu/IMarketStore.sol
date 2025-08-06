// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title IMarketStore
 * @dev Interface for the MarketStore contract on Pingu protocol
 */
interface IMarketStore {
    // Structs
    struct Market {
        string name;
        string category;
        address chainlinkFeed;
        uint256 maxLeverage;
        uint256 maxDeviation;
        uint256 fee;
        uint256 liqThreshold;
        uint256 fundingFactor;
        uint256 minOrderAge;
        uint256 pythMaxAge;
        bytes32 pythFeed;
        bool allowChainlinkExecution;
        bool isReduceOnly;
    }
    // Market functions
    function get(string calldata market) external view returns (Market memory);
    function getMany(string[] calldata _markets) external view returns (Market[] memory);
    function getMarketByIndex(uint256 index) external view returns (string memory);
    function getMarketCount() external view returns (uint256);
    function getMarketList() external view returns (string[] memory);
    function marketList(uint256 index) external view returns (string memory);
} 
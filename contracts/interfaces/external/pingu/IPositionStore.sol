// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title IPositionStore
 * @dev Interface for the PositionStore contract on Pingu protocol
 */
interface IPositionStore {
    // Structs
    struct Position {
        address user;
        address asset;
        string market;
        bool isLong;
        uint256 size;
        uint256 margin;
        int256 fundingTracker;
        uint256 price;
        uint256 timestamp;
    }
    
    function getPosition(address user, address asset, string calldata market) external view returns (Position memory);
    function getPositionCount() external view returns (uint256);
    
    // Multiple positions retrieval methods
    function getPositions(bytes32[] calldata keys) external view returns (Position[] memory);
    function getPositions(uint256 length, uint256 offset) external view returns (Position[] memory);
    function getPositions(address[] calldata users, address[] calldata assets, string[] calldata markets) external view returns (Position[] memory);
    function getUserPositions(address user) external view returns (Position[] memory);
} 
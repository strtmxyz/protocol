// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@pythnetwork/pyth-sdk-solidity/IPyth.sol";
import "@pythnetwork/pyth-sdk-solidity/PythStructs.sol";

/// @title PythAggregator
/// @notice Pyth Network price aggregator for testing purposes
/// @dev Implements Chainlink V3 interface for compatibility with AssetHandler
contract PythAggregator {
    IPyth public immutable pyth;
    bytes32 public immutable priceFeedId;
    
    event PriceUpdated(bytes32 indexed priceFeedId, int64 price, uint64 timestamp);
    
    constructor(address _pyth, bytes32 _priceFeedId) {
        pyth = IPyth(_pyth);
        priceFeedId = _priceFeedId;
    }
    
    /// @notice Get the latest price from Pyth Network
    /// @return price The latest price with 8 decimals (Chainlink format)
    function getPrice() external view returns (int256) {
        try pyth.getPriceNoOlderThan(priceFeedId, 300) returns (PythStructs.Price memory priceData) {
            // Convert Pyth price to Chainlink format (8 decimals)
            return _convertPythPriceToChainlink(priceData);
        } catch {
            revert("Failed to get price from Pyth");
        }
    }
    
    /// @notice Get the latest round data (Chainlink V3 interface compatibility)
    /// @return roundId The round ID (always 1 for Pyth)
    /// @return answer The latest price with 8 decimals
    /// @return startedAt The timestamp when the round started
    /// @return updatedAt The timestamp when the round was updated
    /// @return answeredInRound The round ID when the answer was computed
    function latestRoundData() external view returns (
        uint80 roundId,
        int256 answer,
        uint256 startedAt,
        uint256 updatedAt,
        uint80 answeredInRound
    ) {
        try pyth.getPriceNoOlderThan(priceFeedId, block.timestamp - 300) returns (PythStructs.Price memory priceData) {
            int256 price = _convertPythPriceToChainlink(priceData);
            
            return (
                1, // roundId (always 1 for Pyth)
                price, // answer
                priceData.publishTime, // startedAt
                priceData.publishTime, // updatedAt
                1 // answeredInRound
            );
        } catch {
            revert("Failed to get price from Pyth");
        }
    }
    
    /// @notice Convert Pyth price format to Chainlink format (8 decimals)
    /// @param priceData The Pyth price data
    /// @return The price in Chainlink format (8 decimals)
    function _convertPythPriceToChainlink(PythStructs.Price memory priceData) internal pure returns (int256) {
        if (priceData.price < 0) {
            revert("Negative price not supported");
        }
        
        // Pyth price comes with its own exponent
        // We need to convert it to 8 decimals (Chainlink standard)
        int64 price = priceData.price;
        int32 expo = priceData.expo;
        
        // Calculate the scaling factor needed to reach 8 decimals
        int32 targetDecimals = 8;
        int32 scalingFactor = expo - targetDecimals;
        
        if (scalingFactor > 0) {
            // Need to multiply by 10^scalingFactor
            price = price * int64(uint64(10 ** uint32(scalingFactor)));
        } else if (scalingFactor < 0) {
            // Need to divide by 10^abs(scalingFactor)
            price = price / int64(uint64(10 ** uint32(-scalingFactor)));
        }
        
        return int256(price);
    }
    
    /// @notice Get the price feed ID
    /// @return The price feed ID
    function getPriceFeedId() external view returns (bytes32) {
        return priceFeedId;
    }
    
    /// @notice Get the Pyth contract address
    /// @return The Pyth contract address
    function getPythAddress() external view returns (address) {
        return address(pyth);
    }
}

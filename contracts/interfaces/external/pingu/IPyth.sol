// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title IPyth
 * @dev Interface for the Pyth oracle contract
 */
interface IPyth {
    // Structs
    struct Price {
        int64 price;
        uint64 conf;
        int32 expo;
        uint256 publishTime;
    }

    struct PriceFeed {
        bytes32 id;
        Price price;
        Price emaPrice;
    }

    // Price feed query functions
    function getPrice(bytes32 id) external view returns (Price memory price);
    function getPriceNoOlderThan(bytes32 id, uint256 age) external view returns (Price memory price);
    function getPriceUnsafe(bytes32 id) external view returns (Price memory price);
    
    function getEmaPrice(bytes32 id) external view returns (Price memory price);
    function getEmaPriceNoOlderThan(bytes32 id, uint256 age) external view returns (Price memory price);
    function getEmaPriceUnsafe(bytes32 id) external view returns (Price memory price);
} 
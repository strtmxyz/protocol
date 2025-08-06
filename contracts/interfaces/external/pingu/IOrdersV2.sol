// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title IOrdersV2
 * @dev Interface for the OrdersV2 contract on Pingu protocol
 */
interface IOrdersV2 {
    // Structs
    struct Order {
        uint256 orderId;
        address user;
        address asset;
        string market;
        uint256 margin;
        uint256 size;
        uint256 price;
        uint256 fee;
        bool isLong;
        uint8 orderType;
        bool isReduceOnly;
        uint256 timestamp;
        uint256 expiry;
        uint256 cancelOrderId;
    }

    // Order management
    function submitOrder(
        Order memory params,
        uint256 tpPrice,
        uint256 slPrice
    ) external payable;

    function submitSimpleOrders(
        Order[] memory params,
        uint256[] memory orderIdsToCancel
    ) external payable;

    function cancelOrder(uint256 orderId) external;
    function cancelOrders(uint256[] memory orderIds) external;
} 
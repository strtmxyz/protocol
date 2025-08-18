pragma solidity ^0.8.0;

/**
 * @title IOrderStore
 * @dev Interface for the OrderStore contract on Pingu protocol
 */
interface IOrderStore {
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

    function get(uint256 orderId) external view returns (Order memory);
    function getMany(uint256[] calldata orderIds) external view returns (Order[] memory);
    function getMarketOrderCount() external view returns (uint256);
    function getMarketOrders(uint256 length) external view returns (Order[] memory);
    function getTriggerOrderCount() external view returns (uint256);
    function getTriggerOrders(uint256 length, uint256 offset) external view returns (Order[] memory);
    function getUserOrderCount(address user) external view returns (uint256);
    function getUserOrders(address user) external view returns (Order[] memory);
}

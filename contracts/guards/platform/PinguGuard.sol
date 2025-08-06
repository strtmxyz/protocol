// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "../../interfaces/guards/IPlatformGuard.sol";
import "../../utils/TxDataUtils.sol";
import "../../interfaces/IHasSupportedAsset.sol";
import "../../interfaces/IVault.sol";
import "../../interfaces/ITransactionTypes.sol";
import "../../interfaces/external/pingu/IOrdersV2.sol";
import "../../interfaces/external/pingu/IPositions.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";

/*//////////////////////////////////////////////////////////////
                            CUSTOM ERRORS
//////////////////////////////////////////////////////////////*/

// Asset validation errors
error UnsupportedDestinationAsset(address vault, address asset);
error UnsupportedSourceAsset(address vault, address asset);

// Transaction validation errors
error RecipientIsNotVault(address vault, address recipient);
error PayableAmountMustBeGreaterThanZero(uint256 amount);
error UnsupportedOperation(bytes4 selector);
error InvalidMarketName(string market);

/// @title PinguGuard
/// @notice Guard for Pingu protocol
/// @dev Validates calls to Pingu protocol to ensure they are safe for vault operations
contract PinguGuard is TxDataUtils, IPlatformGuard, ITransactionTypes, Initializable {

    string public override platformName;
    
    // Method selectors for Pingu protocol
    // Order management
    bytes4 public constant SUBMIT_ORDER = IOrdersV2.submitOrder.selector;
    bytes4 public constant SUBMIT_SIMPLE_ORDERS = IOrdersV2.submitSimpleOrders.selector;
    bytes4 public constant CANCEL_ORDER_SELECTOR = IOrdersV2.cancelOrder.selector;
    bytes4 public constant CANCEL_ORDERS_SELECTOR = IOrdersV2.cancelOrders.selector;
    
    // Position management
    bytes4 public constant INCREASE_POSITION = IPositions.increasePosition.selector;
    bytes4 public constant DECREASE_POSITION = IPositions.decreasePosition.selector;
    bytes4 public constant CLOSE_POSITION_WITHOUT_PROFIT = IPositions.closePositionWithoutProfit.selector;
    bytes4 public constant ADD_MARGIN = IPositions.addMargin.selector;
    bytes4 public constant REMOVE_MARGIN = IPositions.removeMargin.selector;

    /// @notice Initialize the guard with platform name
    function initialize() public initializer {
        platformName = "PinguGuard";
    }

    /// @notice Validates calls to Pingu protocol
    /// @param _vault The vault making the call
    /// @param _to The Pingu contract address
    /// @param _data The call data
    /// @return txType The type of transaction
    function txGuard(
        address _vault, 
        address _to, 
        bytes memory _data
    ) public override returns (uint16 txType) {
        bytes4 method = getMethod(_data);
        
        // Order submission methods
        if (method == SUBMIT_ORDER) {
            return handleSubmitOrder(_vault, _to, _data);
        }
        else if (method == SUBMIT_SIMPLE_ORDERS) {
            return handleSubmitSimpleOrders(_vault, _to, _data);
        }
        
        // Order cancellation methods
        else if (method == CANCEL_ORDER_SELECTOR || method == CANCEL_ORDERS_SELECTOR) {
            emit CancelOrder(_vault, _to, 0);
            return uint16(TransactionType.CancelOrder);
        }
        
        // Position management methods
        else if (method == INCREASE_POSITION || method == DECREASE_POSITION) {
            emit ModifyPosition(_vault, _to, 0, 0);
            return uint16(TransactionType.ModifyPosition);
        }
        else if (method == CLOSE_POSITION_WITHOUT_PROFIT) {
            // Market name not used in event but extracted for potential future use
            (,string memory market,) = abi.decode(getParams(_data), (address, string, bytes[]));
            emit ModifyPosition(_vault, _to, 0, 0);
            return uint16(TransactionType.ModifyPosition);
        }
        
        // Margin management methods
        else if (method == ADD_MARGIN) {
            (address asset, string memory market, uint256 margin) = abi.decode(getParams(_data), (address, string, uint256));
            emit AddMargin(_vault, _to, asset, market, margin);
            return uint16(TransactionType.ModifyMargin);
        }
        else if (method == REMOVE_MARGIN) {
            (address asset, string memory market, uint256 margin,) = abi.decode(getParams(_data), (address, string, uint256, bytes[]));
            emit RemoveMargin(_vault, _to, asset, market, margin);
            return uint16(TransactionType.ModifyMargin);
        }
        
        // Default handling for unrecognized methods
        else {
            return uint16(TransactionType.Exchange);
        }
    }

    /// @notice Validates calls to Pingu protocol with ETH value
    /// @param _vault The vault making the call
    /// @param _to The Pingu contract address
    /// @param _data The call data
    /// @param _nativeTokenAmount The ETH amount being sent
    /// @return txType The type of transaction
    function txGuard(
        address _vault, 
        address _to, 
        bytes memory _data, 
        uint256 _nativeTokenAmount
    ) public override returns (uint16 txType) {
        // Validate ETH transactions
        validateEthTransaction(_vault, _nativeTokenAmount);
        
        bytes4 method = getMethod(_data);
        
        // Order submission methods with ETH
        if (method == SUBMIT_ORDER) {
            return handleSubmitOrderWithETH(_vault, _to, _data, _nativeTokenAmount);
        }
        else if (method == SUBMIT_SIMPLE_ORDERS) {
            return handleSubmitSimpleOrdersWithETH(_vault, _to, _data, _nativeTokenAmount);
        }
        
        // Margin management with ETH
        else if (method == ADD_MARGIN) {
            (,string memory market,) = abi.decode(getParams(_data), (address, string, uint256));
            emit AddMargin(_vault, _to, address(0), market, _nativeTokenAmount);
            return uint16(TransactionType.ModifyMargin);
        }
        
        // Default handling for unrecognized methods
        else {
            return uint16(TransactionType.Exchange);
        }
    }
    
    /// @notice Handle SUBMIT_ORDER calls
    function handleSubmitOrder(
        address _vault, 
        address _to, 
        bytes memory _data
    ) internal returns (uint16) {
        try this.decodeSubmitOrderData(getParams(_data)) returns (string memory market, uint256 size, address asset, uint256 margin, bool isLong) {
            emit SubmitOrder(_vault, _to, asset, market, margin, size, isLong);
            return uint16(TransactionType.SubmitOrder);
        } catch {
            // If decoding fails, use default values
            emit SubmitOrder(_vault, _to, address(0), "ETH-USD", 0, 0, true);
        }
        return uint16(TransactionType.SubmitOrder);
    }
    
    /// @notice Handle SUBMIT_SIMPLE_ORDERS calls
    function handleSubmitSimpleOrders(
        address _vault, 
        address _to, 
        bytes memory _data
    ) internal returns (uint16) {
        (IOrdersV2.Order[] memory orders, ) = abi.decode(getParams(_data), (IOrdersV2.Order[], uint256[]));
        if (orders.length > 0) {
            emit SubmitOrder(_vault, _to, orders[0].asset, orders[0].market, orders[0].margin, orders[0].size, orders[0].isLong);
        } else {
            emit SubmitOrder(_vault, _to, address(0), "", 0, 0, true);
        }
        return uint16(TransactionType.SubmitOrder);
    }
    
    /// @notice Handle SUBMIT_ORDER calls with ETH
    function handleSubmitOrderWithETH(
        address _vault, 
        address _to, 
        bytes memory _data,
        uint256 _nativeTokenAmount
    ) internal returns (uint16) {
        try this.decodeSubmitOrderData(getParams(_data)) returns (string memory market, uint256 size, address asset, uint256 margin, bool isLong) {
            // For ETH transactions, the asset should be address(0)
            emit SubmitOrder(_vault, _to, address(0), market, _nativeTokenAmount, size, isLong);
            return uint16(TransactionType.SubmitOrder);
        } catch {
            // If decoding fails, use default values
            emit SubmitOrder(_vault, _to, address(0), "ETH-USD", _nativeTokenAmount, _nativeTokenAmount, true);
        }
        return uint16(TransactionType.SubmitOrder);
    }
    
    /// @notice External helper to decode submit order data for use with try/catch
    function decodeSubmitOrderData(bytes memory _params) external pure returns (
        string memory market,
        uint256 size,
        address asset,
        uint256 margin,
        bool isLong
    ) {
        (IOrdersV2.Order memory order, , ) = abi.decode(_params, (IOrdersV2.Order, uint256, uint256));
        return (order.market, order.size, order.asset, order.margin, order.isLong);
    }
    
    /// @notice Handle SUBMIT_SIMPLE_ORDERS calls with ETH
    function handleSubmitSimpleOrdersWithETH(
        address _vault, 
        address _to, 
        bytes memory _data,
        uint256 _nativeTokenAmount
    ) internal returns (uint16) {
        (IOrdersV2.Order[] memory orders, ) = abi.decode(getParams(_data), (IOrdersV2.Order[], uint256[]));
        if (orders.length > 0) {
            emit SubmitOrder(_vault, _to, address(0), orders[0].market, _nativeTokenAmount, orders[0].size, orders[0].isLong);
        } else {
            emit SubmitOrder(_vault, _to, address(0), "", _nativeTokenAmount, 0, true);
        }
        return uint16(TransactionType.SubmitOrder);
    }
    
    /// @notice Validate ETH transaction
    function validateEthTransaction(
        address _vault,
        uint256 _nativeTokenAmount
    ) internal view {
        if (_nativeTokenAmount <= 0) revert PayableAmountMustBeGreaterThanZero(_nativeTokenAmount);
        
        IHasSupportedAsset supportedAsset = IHasSupportedAsset(_vault);
        if (!supportedAsset.isSupportedAsset(address(0))) revert UnsupportedSourceAsset(_vault, address(0));
    }
}
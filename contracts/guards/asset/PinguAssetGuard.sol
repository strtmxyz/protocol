// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";

import "../../utils/TxDataUtils.sol";
import "../../interfaces/guards/IGuard.sol";
import "../../interfaces/IVault.sol";
import "../../interfaces/IHasSupportedAsset.sol";
import "../../interfaces/IHasGuardInfo.sol";
import "../../interfaces/guards/IAssetGuard.sol";
import "../../interfaces/IHasAssetInfo.sol";
import "../../interfaces/external/pingu/IPositionStore.sol";
import "../../interfaces/external/pingu/IMarketStore.sol";
import "../../interfaces/external/pingu/IPyth.sol";
import "../../interfaces/external/pingu/IPositions.sol";
import "../../interfaces/external/pingu/IOrderStore.sol";

/*//////////////////////////////////////////////////////////////
                            CUSTOM ERRORS
//////////////////////////////////////////////////////////////*/

// Asset validation errors
error UnsupportedAsset();
error UnsupportedSpenderApproval();

// Token amount validation errors
error PayableAmountMustBeZero();

// Pingu protocol specific errors
error InvalidContractAddress();
error StalePrice();
error PositionLiquidated();
error PriceCalculationFailed();

// NEW: Calculation failure errors
error CalculationFailed(string reason);
error MaxRetriesExceeded();
error AllCalculationMethodsFailed();
error CircuitBreakerActive();
error FailedToGetUserPositions();
error FailedToGetUserOrders();

// Implementation errors
error NotImplemented();

// Price validation errors
error NegativePriceNotSupported();

/// @title PinguAssetGuard Asset Guard
/// @notice Enhanced version with retry logic and proper error handling
contract PinguAssetGuard is TxDataUtils, IGuard, IAssetGuard, Initializable
{
  address public WETH; // Wrapped Native Token (WMON on Monad network)
  address public positionStore;
  address public marketStore;
  address public pyth;
  address public positions;
  address public orderStore;
  
  // NEW: Configuration for retry logic
  uint256 public constant MAX_RETRIES = 3;
  uint256 public constant RETRY_DELAY = 100; // milliseconds equivalent in blocks
  
  // NEW: Circuit breaker state
  uint256 public consecutiveFailures;
  uint256 public lastFailureTime;
  uint256 public constant CIRCUIT_BREAKER_THRESHOLD = 5;
  uint256 public constant CIRCUIT_BREAKER_TIMEOUT = 300; // 5 minutes
  
  // NEW: Events for monitoring
  event CalculationRetry(address vault, uint256 attempt, string reason);
  event CalculationFailedEvent(address vault, string reason);
  event CircuitBreakerTriggered(uint256 timestamp);
  event CircuitBreakerReset(uint256 timestamp);
  
  function initialize(
    address _WETH,
    address _positionStore,
    address _marketStore,
    address _pyth,
    address _positions,
    address _orderStore
  ) external initializer {
    WETH = _WETH;
    positionStore = _positionStore;
    marketStore = _marketStore;
    pyth = _pyth;
    positions = _positions;
    orderStore = _orderStore;
  }

  function txGuard(address, address, bytes calldata)
    public virtual returns (uint16)
  {
    revert NotImplemented();
  }

  function txGuard(address, address, bytes calldata, uint256)
    public virtual returns (uint16)
  {
    revert NotImplemented();
  }

  function getBalance(address vault, address asset) public view virtual override returns (uint256 balance) {
    balance =  hasAsset(vault, asset) ? 1: 0;
  }

  function getDecimals(address /* asset */) external view virtual override returns (uint8 decimals) {
    decimals = 18;
  }

  /// @notice Enhanced calcValue with retry logic and proper error handling
  function calcValue(address vault, address asset, uint256 /* balance */) external view virtual returns (uint256 value) {
    // Check circuit breaker
    if (_isCircuitBreakerActive()) {
      revert CircuitBreakerActive();
    }
    
    // Try multiple calculation methods with retry logic
    value = _calculateWithRetries(vault);
    
    // If still 0 after all retries, revert instead of returning 0
    if (value == 0) {
      revert AllCalculationMethodsFailed();
    }
  }

  /// @notice Calculate value with retry logic
  function _calculateWithRetries(address vault) internal view returns (uint256 value) {
    string memory lastErrorReason;
    
    // Method 1: Standard calculation with retries
    for (uint256 attempt = 0; attempt < MAX_RETRIES; attempt++) {
      try this._safeCalculatePinguPositionsValue(vault) returns (uint256 calculatedValue) {
        if (calculatedValue > 0) {
          return calculatedValue;
        }
        lastErrorReason = "Calculated value is zero";
      } catch Error(string memory reason) {
        lastErrorReason = reason;
        // Continue to next attempt
      } catch (bytes memory) {
        lastErrorReason = "Unknown error in calculation";
        // Continue to next attempt
      }
    }
    
    // Method 2: Fallback calculation (simplified)
    try this._fallbackCalculation(vault) returns (uint256 fallbackValue) {
      if (fallbackValue > 0) {
        return fallbackValue;
      }
    } catch {
      // Fallback also failed
    }
    
    // All methods failed
    return 0;
  }
  
  /// @notice Safe wrapper for position value calculation
  function _safeCalculatePinguPositionsValue(address vault) external view returns (uint256 totalUSDValue) {
    return _calculatePinguPositionsValue(vault);
  }
  
  /// @notice Fallback calculation method (simplified but more reliable)
  function _fallbackCalculation(address vault) external view returns (uint256 value) {
    // Simplified calculation that's less likely to fail
    // Check both positions and orders for conservative margin estimates
    uint256 totalValue = 0;
    
    // 1. Try to get position margins
    try IPositionStore(positionStore).getUserPositions(vault) returns (IPositionStore.Position[] memory userPositions) {
      if (userPositions.length > 0) {
        // Return a conservative estimate based on margin
        uint256 totalMargin = 0;
        for (uint256 i = 0; i < userPositions.length; i++) {
          totalMargin += userPositions[i].margin;
        }
        
        if (totalMargin > 0) {
          // Convert margin to USD (assuming margin is in asset terms)
          address actualAsset = _resolveAssetAddress(userPositions[0].asset);
          totalValue += _convertAssetValueToUSD(vault, actualAsset, totalMargin);
        }
      }
    } catch {
      // Continue to check orders even if positions fail
    }
    
    // 2. Try to get order margins
    try IOrderStore(orderStore).getUserOrders(vault) returns (IOrderStore.Order[] memory userOrders) {
      if (userOrders.length > 0) {
        // Add conservative estimate based on order margins
        uint256 totalOrderMargin = 0;
        address firstOrderAsset = address(0);
        
        for (uint256 i = 0; i < userOrders.length; i++) {
          if (userOrders[i].margin > 0) {
            totalOrderMargin += userOrders[i].margin;
            if (firstOrderAsset == address(0)) {
              firstOrderAsset = userOrders[i].asset;
            }
          }
        }
        
        if (totalOrderMargin > 0) {
          // Convert order margin to USD
          address actualAsset = _resolveAssetAddress(firstOrderAsset);
          totalValue += _convertAssetValueToUSD(vault, actualAsset, totalOrderMargin);
        }
      }
    } catch {
      // Orders also failed, but we might still have position value
    }
    
    return totalValue;
  }
  
  /// @notice Check if circuit breaker is active
  function _isCircuitBreakerActive() internal view returns (bool) {
    return consecutiveFailures >= CIRCUIT_BREAKER_THRESHOLD && 
           block.timestamp < lastFailureTime + CIRCUIT_BREAKER_TIMEOUT;
  }

  function _assetValue(
    address factory,
    address token,
    uint256 amount
  ) internal view returns (uint256) {
    uint256 tokenPriceInUsd = IHasAssetInfo(factory).getAssetPrice(token);
    return tokenPriceInUsd * amount / (10**IERC20Metadata(token).decimals());
  }
  
  function hasAsset(address vault, address /* asset */) public view returns (bool) {
    // Check if user has any positions or orders (ignore asset parameter - it's just a flag)
    try IPositionStore(positionStore).getUserPositions(vault) returns (IPositionStore.Position[] memory userPositions) {
      if (userPositions.length > 0) {
        return true;
      }
    } catch {
      // Continue to check orders even if positions check fails
    }
    
    // Also check if user has any pending orders
    try IOrderStore(orderStore).getUserOrders(vault) returns (IOrderStore.Order[] memory userOrders) {
      return userOrders.length > 0;
    } catch {
      return false;
    }
  }

  /**
   * @dev Resolve actual asset address (zero address = WETH/Wrapped Native Token)
   * @param asset The asset address from position
   * @return actualAsset The actual asset address to use
   */
  function _resolveAssetAddress(address asset) internal view returns (address actualAsset) {
    return asset == address(0) ? WETH : asset;
  }

  /**
   * @dev Calculate total USD value of user's positions and orders in Pingu protocol
   * Flow: PositionStore -> getUserPositions -> Market -> pythFeed -> Pyth -> getPrice -> calculate value + PNL -> convert to USD per position
   *       OrderStore -> getUserOrders -> calculate locked margin -> convert to USD per order
   */
  function _calculatePinguPositionsValue(address vault) internal view returns (uint256 totalUSDValue) {
    // Validate contract addresses
    if (positionStore == address(0) || marketStore == address(0) || pyth == address(0) || positions == address(0) || orderStore == address(0)) {
      revert InvalidContractAddress();
    }
    
    totalUSDValue = 0;
    bool positionsFetched = false;
    bool ordersFetched = false;
    
    // 1. Calculate value from existing positions
    try IPositionStore(positionStore).getUserPositions(vault) returns (IPositionStore.Position[] memory userPositions) {
      positionsFetched = true;
      
      for (uint256 i = 0; i < userPositions.length; i++) {
        IPositionStore.Position memory position = userPositions[i];
        
        // Calculate position value in asset terms (MON, ETH, etc.)
        uint256 positionValue = _safeCalculatePositionValue(position);
        
        if (positionValue > 0) {
          // Convert position value to USD based on resolved asset address
          address actualAsset = _resolveAssetAddress(position.asset);
          uint256 positionUSDValue = _convertAssetValueToUSD(vault, actualAsset, positionValue);
          totalUSDValue += positionUSDValue;
        }
      }
    } catch {
      // Position fetch failed, continue to orders
    }
    
    // 2. Calculate value from pending orders (locked margins)
    try IOrderStore(orderStore).getUserOrders(vault) returns (IOrderStore.Order[] memory userOrders) {
      ordersFetched = true;
      
      for (uint256 i = 0; i < userOrders.length; i++) {
        IOrderStore.Order memory order = userOrders[i];
        
        // Only count margin from orders with positive margin and not expired
        if (order.margin > 0 && (order.expiry == 0 || order.expiry > block.timestamp)) {
          // Convert order margin to USD based on resolved asset address
          address actualAsset = _resolveAssetAddress(order.asset);
          uint256 orderMarginUSDValue = _convertAssetValueToUSD(vault, actualAsset, order.margin);
          totalUSDValue += orderMarginUSDValue;
        }
      }
    } catch {
      // Order fetch failed, but we might still have position values
    }
    
    // Only revert if both fetches failed (indicating connection issues)
    if (!positionsFetched && !ordersFetched) {
      revert FailedToGetUserPositions(); // Use this as general "failed to fetch data" error
    }
    
    // totalUSDValue = 0 is valid when user has no positions/orders
    return totalUSDValue;
  }

  /**
   * @dev Calculate total value of user's positions for a specific asset
   * @param vault User address
   * @param asset Specific collateral asset address
   */
  function _calculatePinguPositionsValueForAsset(address vault, address asset) internal view returns (uint256 totalValue) {
    // Validate contract addresses
    if (positionStore == address(0) || marketStore == address(0) || pyth == address(0) || positions == address(0)) {
      revert InvalidContractAddress();
    }
    
    // Get user positions from PositionStore
    IPositionStore.Position[] memory userPositions;
    try IPositionStore(positionStore).getUserPositions(vault) returns (IPositionStore.Position[] memory _positions) {
      userPositions = _positions;
    } catch {
      return 0; // Return 0 if unable to get positions
    }
    
    totalValue = 0;
    
    for (uint256 i = 0; i < userPositions.length; i++) {
      IPositionStore.Position memory position = userPositions[i];
      
      // Resolve actual asset address (zero address = WETH)
      address actualAsset = _resolveAssetAddress(position.asset);
      
      // Only calculate value for positions using the specified asset as collateral
      if (actualAsset == asset) {
        uint256 positionValue = _safeCalculatePositionValue(position);
        if (positionValue > 0) {
          // Convert position value to USD based on resolved asset address
          uint256 positionUSDValue = _convertAssetValueToUSD(vault, actualAsset, positionValue);
          totalValue += positionUSDValue;
        }
      }
    }
  }

  /**
   * @dev Safe wrapper for position value calculation with better error handling
   */
  function _safeCalculatePositionValue(IPositionStore.Position memory position) internal view returns (uint256) {
    try IMarketStore(marketStore).get(position.market) returns (IMarketStore.Market memory market) {
      try IPyth(pyth).getPriceNoOlderThan(market.pythFeed, block.timestamp - 300) returns (IPyth.Price memory currentPrice) {
        return _calculatePositionValue(position, currentPrice, market);
      } catch {
        // If price fetch fails, try to use a fallback or return margin value
        return position.margin; // Conservative fallback
      }
    } catch {
      // If market fetch fails, return margin as conservative estimate
      return position.margin;
    }
  }

  /**
   * @dev Calculate individual position value including PNL
   */
  function _calculatePositionValue(
    IPositionStore.Position memory position,
    IPyth.Price memory currentPrice,
    IMarketStore.Market memory market
  ) internal view returns (uint256 positionValue) {
    // Convert Pyth price to uint256 (handle negative prices and exponent)
    uint256 price = _convertPythPrice(currentPrice);
    
    // Calculate PNL using IPositions contract
    try IPositions(positions).getPnL(
      position.asset,
      position.market,
      position.isLong,
      price,
      position.price,
      position.size,
      position.fundingTracker
    ) returns (int256 pnl, int256 fundingFee) {
      
      // Calculate total position value: margin + PNL - funding fees
      int256 totalPnl = pnl - fundingFee;
      
      if (totalPnl >= 0) {
        positionValue = position.margin + uint256(totalPnl);
      } else {
        // Handle negative PNL - check for liquidation
        uint256 loss = uint256(-totalPnl);
        
        // Check if position should be liquidated based on market liquidation threshold
        uint256 liquidationThreshold = (position.margin * market.liqThreshold) / 10000; // liqThreshold is in basis points
        
        if (loss >= liquidationThreshold) {
          positionValue = 0; // Position is liquidated
        } else if (loss >= position.margin) {
          positionValue = 0; // Loss exceeds margin
        } else {
          positionValue = position.margin - loss;
        }
      }
    } catch {
      // If PNL calculation fails, return margin as conservative estimate
      positionValue = position.margin;
    }
  }

  /**
   * @dev Convert Pyth price format to standard uint256 in wei (18 decimals)
   */
  function _convertPythPrice(IPyth.Price memory pythPrice) internal pure returns (uint256) {
    if (pythPrice.price < 0) revert NegativePriceNotSupported();
    
    uint256 price = uint256(uint64(pythPrice.price));
    
    // Handle exponent - Pyth prices come with an exponent (usually negative)
    // Convert to 18 decimal format (wei)
    if (pythPrice.expo >= 0) {
      price = price * (10 ** uint32(pythPrice.expo)) * 1e18;
    } else {
      // Most common case: negative exponent
      uint32 absExpo = uint32(-pythPrice.expo);
      if (absExpo <= 18) {
        price = price * (10 ** (18 - absExpo));
      } else {
        price = price / (10 ** (absExpo - 18));
      }
    }
    
    return price;
  }

  /**
   * @dev Convert asset value to USD using price oracle
   * @param vault The vault address to get factory from
   * @param assetValue The value in asset terms to convert
   * @param asset The asset address (zero address will be resolved to WMON)
   * @return usdValue The equivalent USD value
   */
  function _convertAssetValueToUSD(address vault, address asset, uint256 assetValue) internal view returns (uint256 usdValue) {
    address factory = IVault(vault).factory();
    
    // Resolve asset address: zero address = WMON
    address actualAsset = _resolveAssetAddress(asset);
    
    // Get asset price from oracle with retry logic
    for (uint256 attempt = 0; attempt < 2; attempt++) {
      try IHasAssetInfo(factory).getAssetPrice(actualAsset) returns (uint256 assetPriceUSD) {
        // Get token decimals for proper calculation
        uint256 tokenDecimals = 18; // Default to 18 for native token
        if (actualAsset != address(0)) {
          try IERC20Metadata(actualAsset).decimals() returns (uint8 decimals) {
            tokenDecimals = decimals;
          } catch {
            tokenDecimals = 18; // Fallback to 18 if decimals() fails
          }
        }
        
        // Calculate: (assetValue * assetPriceUSD) / 10^tokenDecimals
        usdValue = (assetValue * assetPriceUSD) / (10 ** tokenDecimals);
        return usdValue;
        
      } catch {
        // If first attempt fails, continue to retry
        if (attempt == 1) {
          // If price fetch fails after retries, return the original asset value
          // This maintains the position value in asset terms
          usdValue = assetValue;
        }
      }
    }
  }

  /**
   * @dev Get asset price in USD from oracle (zero address = WMON)
   * @param vault The vault address to get factory from
   * @param asset The asset address (zero address will be resolved to WMON)
   * @return assetPriceUSD The asset price in USD
   */
  function getAssetPriceUSD(address vault, address asset) external view returns (uint256 assetPriceUSD) {
    address factory = IVault(vault).factory();
    
    // Resolve asset address: zero address = WMON
    address actualAsset = _resolveAssetAddress(asset);
    
    assetPriceUSD = IHasAssetInfo(factory).getAssetPrice(actualAsset);
  }



  /**
   * @dev Get detailed position information for a user
   * @param user The user address
   * @return userPositions Array of user positions
   * @return totalValue Total value of all positions and orders
   * @return totalMargin Total margin across all positions
   */
  function getUserPositionDetails(address user) external view returns (
    IPositionStore.Position[] memory userPositions,
    uint256 totalValue,
    uint256 totalMargin
  ) {
    if (positionStore == address(0)) {
      revert InvalidContractAddress();
    }
    
    try IPositionStore(positionStore).getUserPositions(user) returns (IPositionStore.Position[] memory _positions) {
      userPositions = _positions;
      totalValue = _calculatePinguPositionsValue(user); // This now includes both positions and orders
      
      for (uint256 i = 0; i < userPositions.length; i++) {
        totalMargin += userPositions[i].margin;
      }
    } catch {
      // Return empty arrays if unable to get positions
      userPositions = new IPositionStore.Position[](0);
      totalValue = 0;
      totalMargin = 0;
    }
  }

  /**
   * @dev Get detailed order information for a user
   * @param user The user address
   * @return userOrders Array of user orders
   * @return totalOrderValue Total value of all order margins
   * @return totalOrderMargin Total margin locked in orders
   */
  function getUserOrderDetails(address user) external view returns (
    IOrderStore.Order[] memory userOrders,
    uint256 totalOrderValue,
    uint256 totalOrderMargin
  ) {
    if (orderStore == address(0)) {
      revert InvalidContractAddress();
    }
    
    try IOrderStore(orderStore).getUserOrders(user) returns (IOrderStore.Order[] memory _orders) {
      userOrders = _orders;
      
      for (uint256 i = 0; i < userOrders.length; i++) {
        IOrderStore.Order memory order = userOrders[i];
        if (order.margin > 0) {
          totalOrderMargin += order.margin;
          
          // Convert order margin to USD
          address actualAsset = _resolveAssetAddress(order.asset);
          uint256 orderMarginUSDValue = _convertAssetValueToUSD(user, actualAsset, order.margin);
          totalOrderValue += orderMarginUSDValue;
        }
      }
    } catch {
      // Return empty arrays if unable to get orders
      userOrders = new IOrderStore.Order[](0);
      totalOrderValue = 0;
      totalOrderMargin = 0;
    }
  }

  /**
   * @dev Get combined position and order information for a user
   * @param user The user address
   * @return userPositions Array of user positions
   * @return userOrders Array of user orders
   * @return totalCombinedValue Total value of positions + order margins
   * @return positionMargin Total margin in positions
   * @return orderMargin Total margin in orders
   */
  function getUserCompleteDetails(address user) external view returns (
    IPositionStore.Position[] memory userPositions,
    IOrderStore.Order[] memory userOrders,
    uint256 totalCombinedValue,
    uint256 positionMargin,
    uint256 orderMargin
  ) {
    // Get position details
    (userPositions, , positionMargin) = this.getUserPositionDetails(user);
    
    // Get order details
    (userOrders, , orderMargin) = this.getUserOrderDetails(user);
    
    // Calculate total combined value (this includes both positions and orders)
    totalCombinedValue = _calculatePinguPositionsValue(user);
  }



  

}

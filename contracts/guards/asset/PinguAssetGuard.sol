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

/// @title PinguAssetGuard Asset Guard
contract PinguAssetGuard is TxDataUtils, IGuard, IAssetGuard, Initializable
{
  address public WETH; // Wrapped Native Token (WMON on Monad network)
  address public positionStore;
  address public marketStore;
  address public pyth;
  address public positions;
  
  function initialize(
    address _WETH,
    address _positionStore,
    address _marketStore,
    address _pyth,
    address _positions
  ) public virtual initializer {
    WETH = _WETH;
    positionStore = _positionStore;
    marketStore = _marketStore;
    pyth = _pyth;
    positions = _positions;
  }

  function txGuard(address, address, bytes calldata)
    public virtual returns (uint16)
  {
    revert("not implemented");
  }

  function txGuard(address, address, bytes calldata, uint256)
    public virtual returns (uint16)
  {
    revert("not implemented");
  }


  function getBalance(address vault, address asset) public view virtual override returns (uint256 balance) {
    balance =  hasAsset(vault, asset) ? 1: 0;
  }

  function getDecimals(address /* asset */) external view virtual override returns (uint8 decimals) {
    decimals = 18;
  }

  function calcValue(address vault, address asset, uint256 /* balance */) external view virtual returns (uint256 value) {
    // For PinguAsset, always return total USD value of all positions
    // The asset parameter is just a flag - we calculate total portfolio value
    value = _calculatePinguPositionsValue(vault);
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
    // Check if user has any positions (ignore asset parameter - it's just a flag)
    try IPositionStore(positionStore).getUserPositions(vault) returns (IPositionStore.Position[] memory userPositions) {
      // Simply return true if user has any positions, regardless of asset parameter
      return userPositions.length > 0;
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
   * @dev Calculate total USD value of user's positions in Pingu protocol
   * Flow: PositionStore -> getUserPositions -> Market -> pythFeed -> Pyth -> getPrice -> calculate value + PNL -> convert to USD per position
   */
  function _calculatePinguPositionsValue(address vault) internal view returns (uint256 totalUSDValue) {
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
    
    totalUSDValue = 0;
    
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
   * @dev Safely calculate position value with error handling
   */
  function _safeCalculatePositionValue(IPositionStore.Position memory position) internal view returns (uint256) {
    try IMarketStore(marketStore).get(position.market) returns (IMarketStore.Market memory market) {
      try IPyth(pyth).getPrice(market.pythFeed) returns (IPyth.Price memory currentPrice) {
        // Check if price is not too stale (within 1 hour)
        if (block.timestamp - currentPrice.publishTime > 3600) {
          return 0; // Skip stale prices
        }
        
        return _calculatePositionValue(position, currentPrice, market);
      } catch {
        return 0; // Skip if price fetch fails
      }
    } catch {
      return 0; // Skip if market fetch fails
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
    (int256 pnl, int256 fundingFee) = IPositions(positions).getPnL(
      position.asset,
      position.market,
      position.isLong,
      price,
      position.price,
      position.size,
      position.fundingTracker
    );
    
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
  }

  /**
   * @dev Convert Pyth price format to standard uint256 in wei (18 decimals)
   */
  function _convertPythPrice(IPyth.Price memory pythPrice) internal pure returns (uint256) {
    require(pythPrice.price >= 0, "Negative price not supported");
    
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
    
    // Get asset price from oracle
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
    } catch {
      // If price fetch fails, return the original asset value
      // This maintains the position value in asset terms
      usdValue = assetValue;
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
    
    try IHasAssetInfo(factory).getAssetPrice(actualAsset) returns (uint256 price) {
      assetPriceUSD = price;
    } catch {
      // If price fetch fails, return 0
      assetPriceUSD = 0;
    }
  }



  /**
   * @dev Get detailed position information for a user
   * @param user The user address
   * @return userPositions Array of user positions
   * @return totalValue Total value of all positions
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
      totalValue = _calculatePinguPositionsValue(user);
      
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



  

}

// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "../../interfaces/guards/IPlatformGuard.sol";
import "../../utils/TxDataUtils.sol";
import "../../interfaces/IHasSupportedAsset.sol";
import "../../interfaces/IVault.sol";
import "../../interfaces/ITransactionTypes.sol";
import "../../interfaces/external/ambient/ICrocSwapDex.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";

/*//////////////////////////////////////////////////////////////
                            CUSTOM ERRORS
//////////////////////////////////////////////////////////////*/

// Asset validation errors
error UnsupportedDestinationAsset();
error UnsupportedSourceAsset();

// Transaction validation errors
error RecipientIsNotVault();
error PayableAmountMustBeGreaterThanZero();
error UnsupportedCallpath();

/// @title AmbientGuard
/// @notice Guard for Ambient Finance (formerly CrocSwap) protocol
/// @dev Validates userCmd calls to ensure they are safe for vault operations
contract AmbientGuard is TxDataUtils, IPlatformGuard, ITransactionTypes, Initializable {

    string public override platformName;
    
    // Supported callpaths for Ambient Finance
    // Only support swap operations for now
    uint16 public constant SWAP_PROXY_IDX = 1;

    function initialize() public initializer {
        platformName = "AmbientGuard";
    }

    /// @notice Validates userCmd calls to Ambient protocol
    /// @param _vault The vault making the call
    /// @param _to The Ambient contract address
    /// @param _data The call data containing userCmd
    /// @return txType The type of transaction
    function txGuard(address _vault, address _to, bytes memory _data)
        public override returns (uint16 txType)
    {
        bytes4 method = getMethod(_data);

        if (method == ICrocSwapDex.userCmd.selector) {
            (uint16 callpath, bytes memory cmd) = abi.decode(getParams(_data), (uint16, bytes));
            
            // Only support swap operations
            if (callpath != SWAP_PROXY_IDX) revert UnsupportedCallpath();
            
            _handleSwapCallpath(_vault, _to, cmd);
            txType = uint16(TransactionType.Exchange);
        }

        return txType;
    }

    /// @notice Validates userCmd calls with ETH value
    /// @param _vault The vault making the call
    /// @param _to The Ambient contract address
    /// @param _data The call data containing userCmd
    /// @param _nativeTokenAmount The ETH amount being sent
    /// @return txType The type of transaction
    function txGuard(address _vault, address _to, bytes memory _data, uint256 _nativeTokenAmount)
        public override returns (uint16 txType)
    {
        if (_nativeTokenAmount <= 0) revert PayableAmountMustBeGreaterThanZero();

        IHasSupportedAsset supportedAsset = IHasSupportedAsset(_vault);
        if (!supportedAsset.isSupportedAsset(address(0))) revert UnsupportedSourceAsset();

        bytes4 method = getMethod(_data);

        if (method == ICrocSwapDex.userCmd.selector) {
            (uint16 callpath, bytes memory cmd) = abi.decode(getParams(_data), (uint16, bytes));
            
            // Only support swap operations
            if (callpath != SWAP_PROXY_IDX) revert UnsupportedCallpath();
            
            _handleSwapCallpath(_vault, _to, cmd);
            txType = uint16(TransactionType.Exchange);
        }

        return txType;
    }

    function _handleSwapCallpath(address _vault, address _to, bytes memory cmd) internal {
         // Decode full argument list per Ambient userCmd encoding:
         // abi.encode(base, quote, poolIdx, isBuy, inBaseQty, qty, tip, limitPrice, minOut, settleFlags)
         (
             address baseToken,
             address quoteToken,
             uint16 _poolIdx,
             bool isBuy,
             bool _inBaseQty,
             uint128 qty,
             uint8 _tip,
             bytes32 _limitPrice,
             uint128 _minOut,
             uint8 _settleFlags
         ) = abi.decode(cmd, (address, address, uint16, bool, bool, uint128, uint8, bytes32, uint128, uint8));

        // Silence unused warnings for decoded fields we don't enforce yet
        if (false) {
            // solhint-disable-next-line no-empty-blocks
            (_poolIdx, _inBaseQty, _tip, _limitPrice, _minOut, _settleFlags);
        }
         
         // Determine source and destination tokens based on swap direction
         address sourceToken;
         address destToken;
         
         if (isBuy) {
             // Buying base with quote
             sourceToken = quoteToken;  // Paying with quote token
             destToken = baseToken;     // Receiving base token
         } else {
             // Selling base for quote  
             sourceToken = baseToken;   // Paying with base token
             destToken = quoteToken;    // Receiving quote token
         }
         
         // Validate both tokens are supported by vault
         IHasSupportedAsset supportedAsset = IHasSupportedAsset(_vault);
         
         // Source token validation (token being spent)
         if (sourceToken != address(0) && !supportedAsset.isSupportedAsset(sourceToken)) {
             revert UnsupportedSourceAsset();
         }
         
         // Destination token validation (token being received)
         if (!supportedAsset.isSupportedAsset(destToken)) {
             revert UnsupportedDestinationAsset();
         }
         
         // Emit event with actual swap data
         emit ExchangeFrom(_vault, _to, sourceToken, qty, destToken);
     }
}
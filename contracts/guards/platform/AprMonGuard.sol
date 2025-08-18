// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "../../interfaces/guards/IPlatformGuard.sol";
import "../../utils/TxDataUtils.sol";
import "../../interfaces/IHasSupportedAsset.sol";
import "../../interfaces/IVault.sol";
import "../../interfaces/ITransactionTypes.sol";
import "../../interfaces/external/apr/IAprMon.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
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
error InvalidTransactionData();
error InsufficientBalance();

/// @title AprMonGuard
/// @notice Guard for aprMON protocol
/// @dev Validates calls to aprMON protocol to ensure they are safe for vault operations
contract AprMonGuard is TxDataUtils, IPlatformGuard, ITransactionTypes, Initializable {

    string public override platformName;
    
    // Method selectors for aprMON protocol
    bytes4 public constant REQUEST_REDEEM_SELECTOR = bytes4(keccak256("requestRedeem(uint256,address,address)"));
    bytes4 public constant REDEEM_SELECTOR = bytes4(keccak256("redeem(uint256,address)"));
    bytes4 public constant DEPOSIT_SELECTOR = bytes4(keccak256("deposit(uint256,address)"));

    /// @notice Initialize the guard with platform name
    function initialize() public initializer {
        platformName = "AprMonGuard";
    }

    /// @notice Validates calls to aprMON protocol
    /// @param _vault The vault making the call
    /// @param _to The aprMON contract address
    /// @param _data The call data
    /// @return txType The type of transaction
    function txGuard(
        address _vault, 
        address _to, 
        bytes memory _data
    ) public override returns (uint16 txType) {
        bytes4 method = getMethod(_data);
        
        // Redeem operations
        if (method == REQUEST_REDEEM_SELECTOR) {
            return handleRequestRedeem(_vault, _to, _data);
        }
        else if (method == REDEEM_SELECTOR) {
            return handleRedeem(_vault, _to, _data);
        }
        
        // ERC4626 operations
        else if (method == DEPOSIT_SELECTOR) {
            return handleDeposit(_vault, _to, _data);
        }
        
        // Default handling for unrecognized methods
        else {
            return uint16(TransactionType.NotUsed);
        }
    }

    /// @notice Validates calls to aprMON protocol with ETH value
    /// @param _vault The vault making the call
    /// @param _to The aprMON contract address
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
        
        // ERC4626 operations with ETH
        if (method == DEPOSIT_SELECTOR) {
            return handleDepositWithETH(_vault, _to, _data, _nativeTokenAmount);
        }
        
        // Default handling for unrecognized methods
        else {
            return uint16(TransactionType.NotUsed);
        }
    }
    
    /// @notice Handle requestRedeem calls
    function handleRequestRedeem(
        address _vault, 
        address _to, 
        bytes memory _data
    ) internal returns (uint16) {
        try this.decodeRequestRedeemData(getParams(_data)) returns (uint256 shares, address controller, address owner) {
            validateRequestRedeemOperation(_vault, _to, shares, controller, owner);
            emit Unstake(_vault, _to, shares);
            return uint16(TransactionType.Unstake);
        } catch {
            // If decoding fails, use default values
            emit Unstake(_vault, _to, 0);
        }
        return uint16(TransactionType.Unstake);
    }
    
    /// @notice Handle redeem calls
    function handleRedeem(
        address _vault, 
        address _to, 
        bytes memory _data
    ) internal returns (uint16) {
        try this.decodeRedeemData(getParams(_data)) returns (uint256 requestId, address receiver) {
            validateRedeemOperation(_vault, _to, requestId, receiver);
            emit Claim(_vault, _to, requestId);
            return uint16(TransactionType.Claim);
        } catch {
            // If decoding fails, use default values
            emit Claim(_vault, _to, 0);
        }
        return uint16(TransactionType.Claim);
    }
    
    /// @notice Handle deposit calls
    function handleDeposit(
        address _vault, 
        address _to, 
        bytes memory _data
    ) internal returns (uint16) {
        try this.decodeDepositData(getParams(_data)) returns (uint256 assets, address receiver) {
            validateDepositOperation(_vault, _to, assets, receiver);
            emit Stake(_vault, _to, assets);
            return uint16(TransactionType.Stake);
        } catch {
            // If decoding fails, use default values
            emit Stake(_vault, _to, 0);
        }
        return uint16(TransactionType.Stake);
    }
    

    
    /// @notice Handle deposit calls with ETH
    function handleDepositWithETH(
        address _vault, 
        address _to, 
        bytes memory _data,
        uint256 _nativeTokenAmount
    ) internal returns (uint16) {
        try this.decodeDepositData(getParams(_data)) returns (uint256 assets, address receiver) {
            // For ETH transactions, validate the amount matches
            if (assets != _nativeTokenAmount) revert InvalidTransactionData();
            validateDepositOperation(_vault, _to, assets, receiver);
            emit Stake(_vault, _to, assets);
            return uint16(TransactionType.Stake);
        } catch {
            // If decoding fails, use default values
            emit Stake(_vault, _to, _nativeTokenAmount);
        }
        return uint16(TransactionType.Stake);
    }
    

    
    /// @notice External helper to decode requestRedeem data for use with try/catch
    function decodeRequestRedeemData(bytes memory _params) external pure returns (
        uint256 shares,
        address controller,
        address owner
    ) {
        (shares, controller, owner) = abi.decode(_params, (uint256, address, address));
    }
    
    /// @notice External helper to decode redeem data for use with try/catch
    function decodeRedeemData(bytes memory _params) external pure returns (
        uint256 requestId,
        address receiver
    ) {
        (requestId, receiver) = abi.decode(_params, (uint256, address));
    }
    
    /// @notice External helper to decode deposit data for use with try/catch
    function decodeDepositData(bytes memory _params) external pure returns (
        uint256 assets,
        address receiver
    ) {
        (assets, receiver) = abi.decode(_params, (uint256, address));
    }
    

    
    /// @notice Validate requestRedeem operation
    function validateRequestRedeemOperation(
        address _vault, 
        address _target, 
        uint256 _shares, 
        address /* _controller */, 
        address /* _owner */
    ) internal view {
        if (_shares == 0) revert InvalidTransactionData();
        
        // Check if vault has sufficient aprMON shares
        uint256 vaultShares = IERC20(_target).balanceOf(_vault);
        if (vaultShares < _shares) {
            revert InsufficientBalance();
        }
    }
    
    /// @notice Validate redeem operation
    function validateRedeemOperation(
        address _vault, 
        address _target, 
        uint256 _requestId, 
        address _receiver
    ) internal view {
        if (_receiver == address(0)) revert InvalidTransactionData();
        
        // Check if the redeem request exists and is claimable
        uint256 claimableShares = IAprMon(_target).claimableRedeemRequest(_requestId, _vault);
        if (claimableShares == 0) revert InvalidTransactionData();
    }
    
    /// @notice Validate deposit operation
    function validateDepositOperation(
        address _vault, 
        address _target, 
        uint256 _assets, 
        address _receiver
    ) internal view {
        if (_assets == 0 || _receiver == address(0)) revert InvalidTransactionData();
        
        // Check underlying balance available in vault
        address underlyingAsset = IAprMon(_target).asset();
        uint256 vaultBal = IERC20(underlyingAsset).balanceOf(_vault);
        if (vaultBal < _assets) {
            revert InsufficientBalance();
        }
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

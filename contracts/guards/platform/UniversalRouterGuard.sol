// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {Path} from "@uniswap/v3-periphery/contracts/libraries/Path.sol";

import "../../interfaces/guards/IPlatformGuard.sol";
import "../../interfaces/IHasSupportedAsset.sol";
import "../../interfaces/ITransactionTypes.sol";
import "../../utils/TxDataUtils.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import "../../interfaces/external/uniswap/universal/IUniversalRouter.sol";

/*//////////////////////////////////////////////////////////////
                            CUSTOM ERRORS
//////////////////////////////////////////////////////////////*/

// Asset validation errors
error UnsupportedDestinationAsset();
error UnsupportedSourceAsset();

// Transaction validation errors
error RecipientIsNotVault();
error PayableAmountMustBeGreaterThanZero();
error InvalidCommandsInputsLength();
error UnsupportedUniversalRouterSelector();
error UnsupportedUniversalRouterCommand(uint8 command);
error InvalidPermitSpender();

/// @title UniversalRouterGuard
/// @notice Guard for Uniswap Universal Router `execute` calls (swap-only + Permit2)
/// @dev Supports swap commands (V2/V3 exact in/out), optional wrap/unwrap, and Permit2 permit/transfer commands
contract UniversalRouterGuard is TxDataUtils, IPlatformGuard, ITransactionTypes, Initializable {
  using Path for bytes;

  string public override platformName;

  // Command ids (mask with 0x1f as per docs)
  uint8 private constant CMD_V3_SWAP_EXACT_IN = 0x00;
  uint8 private constant CMD_V3_SWAP_EXACT_OUT = 0x01;
  uint8 private constant CMD_PERMIT2_TRANSFER_FROM = 0x02;
  uint8 private constant CMD_PERMIT2_PERMIT_BATCH = 0x03;
  uint8 private constant CMD_SWEEP = 0x04; // not supported
  uint8 private constant CMD_TRANSFER = 0x05; // not supported
  uint8 private constant CMD_PAY_PORTION = 0x06; // not supported
  uint8 private constant CMD_V2_SWAP_EXACT_IN = 0x08;
  uint8 private constant CMD_V2_SWAP_EXACT_OUT = 0x09;
  uint8 private constant CMD_PERMIT2_PERMIT = 0x0a;
  uint8 private constant CMD_WRAP_ETH = 0x0b;
  uint8 private constant CMD_UNWRAP_WETH = 0x0c;
  uint8 private constant CMD_PERMIT2_TRANSFER_FROM_BATCH = 0x0d;
  uint8 private constant CMD_BALANCE_CHECK_ERC20 = 0x0e; // not supported

  // Local lightweight structs mirroring Permit2 shapes
  struct PermitDetailsLite {
    address token;
    uint160 amount;
    uint48 expiration;
    uint48 nonce;
  }

  struct AllowanceTransferDetailsLite {
    address from;
    address to;
    uint160 amount;
    address token;
  }

  // Method selectors
  bytes4 private constant EXECUTE_DEADLINE_SELECTOR = bytes4(keccak256("execute(bytes,bytes[],uint256)"));
  bytes4 private constant EXECUTE_SELECTOR = bytes4(keccak256("execute(bytes,bytes[])"));

  function initialize() public initializer {
    platformName = "UniversalRouterGuard";
  }

  function txGuard(address _vault, address _to, bytes memory _data)
    public override returns (uint16 txType)
  {
    if (msg.sender != _vault) revert RecipientIsNotVault();

    bytes4 method = getMethod(_data);
    bytes memory commands;
    bytes[] memory inputs;

    if (method == EXECUTE_DEADLINE_SELECTOR) {
      (commands, inputs, /*deadline*/) = abi.decode(getParams(_data), (bytes, bytes[], uint256));
    } else if (method == EXECUTE_SELECTOR) {
      (commands, inputs) = abi.decode(getParams(_data), (bytes, bytes[]));
    } else {
      revert UnsupportedUniversalRouterSelector();
    }

    _validateCommands(_vault, _to, commands, inputs);
    return uint16(TransactionType.Exchange);
  }

  function txGuard(address _vault, address _to, bytes memory _data, uint256 _nativeTokenAmount)
    public override returns (uint16 txType)
  {
    if (_nativeTokenAmount <= 0) revert PayableAmountMustBeGreaterThanZero();
    if (!IHasSupportedAsset(_vault).isSupportedAsset(address(0))) revert UnsupportedSourceAsset();
    return this.txGuard(_vault, _to, _data);
  }

  function _validateCommands(address _vault, address _to, bytes memory commands, bytes[] memory inputs) internal view {
    if (inputs.length != commands.length) revert InvalidCommandsInputsLength();

    IHasSupportedAsset vaultAssets = IHasSupportedAsset(_vault);

    for (uint256 i = 0; i < commands.length; i++) {
      uint8 rawCmd;
      assembly { rawCmd := byte(0, mload(add(commands, add(0x20, i)))) }
      uint8 cmd = rawCmd & 0x1f; // mask per Universal Router docs

      if (cmd == CMD_V3_SWAP_EXACT_IN) {
        (address recipient, uint256 _amountIn, uint256 _amountOutMin, bytes memory path, bool _payerIsUser) = abi.decode(
          inputs[i], (address, uint256, uint256, bytes, bool)
        );
        _validateV3PathAndRecipient(_vault, vaultAssets, recipient, path);
      } else if (cmd == CMD_V3_SWAP_EXACT_OUT) {
        (address recipient, uint256 _amountOut, uint256 _amountInMax, bytes memory path, bool _payerIsUser) = abi.decode(
          inputs[i], (address, uint256, uint256, bytes, bool)
        );
        _validateV3PathAndRecipient(_vault, vaultAssets, recipient, path);
      } else if (cmd == CMD_V2_SWAP_EXACT_IN) {
        (address recipient, uint256 _amountIn2, uint256 _amountOutMin2, address[] memory path, bool _payerIsUser2) = abi.decode(
          inputs[i], (address, uint256, uint256, address[], bool)
        );
        _validateV2PathAndRecipient(_vault, vaultAssets, recipient, path);
      } else if (cmd == CMD_V2_SWAP_EXACT_OUT) {
        (address recipient, uint256 _amountOut2, uint256 _amountInMax2, address[] memory path, bool _payerIsUser3) = abi.decode(
          inputs[i], (address, uint256, uint256, address[], bool)
        );
        _validateV2PathAndRecipient(_vault, vaultAssets, recipient, path);
      } else if (cmd == CMD_WRAP_ETH) {
        (address recipient, uint256 _amountWrap) = abi.decode(inputs[i], (address, uint256));
        if (_vault != recipient) revert RecipientIsNotVault();
        if (!vaultAssets.isSupportedAsset(address(0))) revert UnsupportedSourceAsset();
      } else if (cmd == CMD_UNWRAP_WETH) {
        (address recipient, uint256 _amountMinUnwrap) = abi.decode(inputs[i], (address, uint256));
        if (_vault != recipient) revert RecipientIsNotVault();
        if (!vaultAssets.isSupportedAsset(address(0))) revert UnsupportedDestinationAsset();
      } else if (cmd == CMD_PERMIT2_PERMIT) {
        // PermitSingle: (details(token,amount,expiration,nonce), spender, sigDeadline), signature
        (
          address token,
          uint160 amount,
          uint48 expiration,
          uint48 nonce,
          address spender,
          uint256 sigDeadline,
          bytes memory signature
        ) = abi.decode(inputs[i], (address, uint160, uint48, uint48, address, uint256, bytes));
        // basic sanity (unused vars silence)
        amount; expiration; nonce; sigDeadline; signature;
        if (spender != _to) revert InvalidPermitSpender();
        if (!vaultAssets.isSupportedAsset(token)) revert UnsupportedSourceAsset();
      } else if (cmd == CMD_PERMIT2_PERMIT_BATCH) {
        // PermitBatch: (details[] (token,amount,expiration,nonce), spender, sigDeadline, signature)
        (PermitDetailsLite[] memory details, address spender, uint256 sigDeadline2, bytes memory signature2) =
          abi.decode(inputs[i], (PermitDetailsLite[], address, uint256, bytes));
        sigDeadline2; signature2;
        if (spender != _to) revert InvalidPermitSpender();
        for (uint256 j = 0; j < details.length; j++) {
          if (!vaultAssets.isSupportedAsset(details[j].token)) revert UnsupportedSourceAsset();
        }
      } else if (cmd == CMD_PERMIT2_TRANSFER_FROM) {
        // (address token, address recipient, uint160 amount)
        (address token, address recipient, uint160 _amountTf) = abi.decode(inputs[i], (address, address, uint160));
        if (!vaultAssets.isSupportedAsset(token)) revert UnsupportedSourceAsset();
        if (recipient != _vault) revert RecipientIsNotVault();
      } else if (cmd == CMD_PERMIT2_TRANSFER_FROM_BATCH) {
        // (AllowanceTransferDetails[] batch): each (from,to,amount,token)
        (AllowanceTransferDetailsLite[] memory batchItems) = abi.decode(inputs[i], (AllowanceTransferDetailsLite[]));
        for (uint256 j = 0; j < batchItems.length; j++) {
          if (!vaultAssets.isSupportedAsset(batchItems[j].token)) revert UnsupportedSourceAsset();
          if (batchItems[j].to != _vault) revert RecipientIsNotVault();
        }
      } else {
        // Any other command not permitted
        revert UnsupportedUniversalRouterCommand(cmd);
      }
    }
  }

  function _validateV2PathAndRecipient(
    address _vault,
    IHasSupportedAsset vaultAssets,
    address recipient,
    address[] memory path
  ) internal view {
    if (_vault != recipient) revert RecipientIsNotVault();
    if (!vaultAssets.isSupportedAsset(path[path.length - 1])) revert UnsupportedDestinationAsset();
  }

  function _decodeV3Path(bytes memory path) internal pure returns (address tokenIn, address tokenOut) {
    (tokenIn,,) = path.decodeFirstPool();
    address current;
    bytes memory p = path;
    while (p.hasMultiplePools()) {
      p = p.skipToken();
      (current,,) = p.decodeFirstPool();
    }
    (, tokenOut,) = p.decodeFirstPool();
    if (tokenOut == address(0)) {
      tokenOut = current;
    }
  }

  function _validateV3PathAndRecipient(
    address _vault,
    IHasSupportedAsset vaultAssets,
    address recipient,
    bytes memory path
  ) internal view {
    if (_vault != recipient) revert RecipientIsNotVault();
    (, address tokenOut) = _decodeV3Path(path);
    if (!vaultAssets.isSupportedAsset(tokenOut)) revert UnsupportedDestinationAsset();
  }
}

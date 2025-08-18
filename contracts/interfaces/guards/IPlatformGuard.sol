// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./IGuard.sol";

interface IPlatformGuard is IGuard {
  event UnwrapNativeToken(address vault, address dex, uint256 amountMinimum);
  event ExchangeFrom(address vault, address dex, address sourceAsset, uint256 sourceAmount, address dstAsset);
  event ExchangeTo(address vault, address dex, address sourceAsset, address dstAsset, uint256 dstAmount);
  event AddLiquidity(address vault, address dex, address pair, bytes params);
  event RemoveLiquidity(address vault, address dex, address pair, bytes params);
  event Stake(address vault, address platform, uint256 amount);
  event Unstake(address vault, address platform, uint256 amount);
  event Claim(address vault, address platform, uint256 amount);
  
  // Pingu specific events
  event SubmitOrder(address vault, address dex, address asset, string market, uint256 margin, uint256 size, bool isLong);
  event CancelOrder(address vault, address dex, uint256 orderId);
  event ModifyPosition(address vault, address dex, uint256 orderId, uint256 price);
  event AddMargin(address vault, address dex, address asset, string market, uint256 margin);
  event RemoveMargin(address vault, address dex, address asset, string market, uint256 margin);

  function platformName() external view returns (string memory);
}

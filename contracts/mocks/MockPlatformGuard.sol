// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "../interfaces/guards/IPlatformGuard.sol";
import "../interfaces/ITransactionTypes.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";

/// @title MockPlatformGuard
/// @notice Simple mock platform guard for testing
contract MockPlatformGuard is IPlatformGuard, ITransactionTypes, Initializable, OwnableUpgradeable {
    string public override platformName;

    function initialize() public initializer {
        __Ownable_init(msg.sender);
        platformName = "MockPlatform";
    }

    /// @notice Simple guard that allows all transactions
    function txGuard(address /*_vault*/, address /*_to*/, bytes memory /*_data*/)
        public 
        pure 
        override 
        returns (uint16) 
    {
        return uint16(TransactionType.Exchange);
    }

    /// @notice Simple guard that allows all transactions with ETH
    function txGuard(address /*_vault*/, address /*_to*/, bytes memory /*_data*/, uint256 /*_nativeTokenAmount*/)
        public 
        pure 
        override 
        returns (uint16) 
    {
        return uint16(TransactionType.Exchange);
    }
}
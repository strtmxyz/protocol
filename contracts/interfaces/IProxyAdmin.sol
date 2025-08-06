// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

/**
 * @dev Interface for the ProxyAdmin contract from OpenZeppelin
 */
interface IProxyAdmin {
    /**
     * @dev Returns the current owner of the proxy admin contract.
     */
    function owner() external view returns (address);
    
    /**
     * @dev Returns the current upgrade interface version (OpenZeppelin v5.0.0+)
     */
    function UPGRADE_INTERFACE_VERSION() external view returns (string memory);
    
    /**
     * @dev Returns the current implementation of a proxy.
     * This is needed for upgrading proxies via the upgradeVault function.
     */
    function getProxyImplementation(address proxy) external view returns (address);
    
    /**
     * @dev Returns the admin of a proxy.
     */
    function getProxyAdmin(address proxy) external view returns (address);
    
    /**
     * @dev Changes the admin of a proxy.
     */
    function changeProxyAdmin(address proxy, address newAdmin) external;
    
    /**
     * @dev Upgrades a proxy to a new implementation.
     */
    function upgrade(address proxy, address implementation) external;
    
    /**
     * @dev Upgrades a proxy to a new implementation and calls a function on the new implementation.
     */
    function upgradeAndCall(
        address proxy, 
        address implementation, 
        bytes memory data
    ) external payable;
} 
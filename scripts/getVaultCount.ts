import { ethers } from "hardhat";
import { getCommonConfig } from "../deployment/config/common";

async function main() {
  // Get network information
  const network = await ethers.provider.getNetwork();
  const networkName = network.name === "unknown" ? "hardhat" : network.name;
  
  // Get VaultFactory address from config
  const config = getCommonConfig(networkName);
  const vaultFactoryAddress = config.vaultFactoryAddress;
  
  if (!vaultFactoryAddress || vaultFactoryAddress === '0x0000000000000000000000000000000000000000') {
    console.log("❌ VaultFactory not deployed on this network");
    return;
  }
  
  try {
    // Get VaultFactory contract
    const vaultFactory = await ethers.getContractAt("VaultFactory", vaultFactoryAddress);
    
    // Get total vault count
    const vaultCount = await vaultFactory.getVaultCount();
    console.log(`📊 Total vaults: ${vaultCount}`);
    
    // Get deployed vaults list
    const deployedVaults = await vaultFactory.getDeployedVaults();
    console.log(`✅ Confirmed: ${deployedVaults.length} vaults deployed`);
    
    // Display vault list
    if (deployedVaults.length > 0) {
      console.log("\n📋 Vault list:");
      deployedVaults.forEach((vault: string, index: number) => {
        console.log(`  ${index + 1}. ${vault}`);
      });
    }
    
  } catch (error) {
    console.log("❌ Error:", error);
  }
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });

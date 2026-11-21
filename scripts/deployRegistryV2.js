const hre = require("hardhat");

function requiredAddress(name) {
  const value = process.env[name]?.trim();
  if (!value || !hre.ethers.isAddress(value)) {
    throw new Error(`${name} must be a valid address.`);
  }
  return hre.ethers.getAddress(value);
}

async function main() {
  const bootstrapAuthority = requiredAddress("V2_BOOTSTRAP_AUTHORITY_ADDRESS");
  const recoveryAuthority = requiredAddress("V2_RECOVERY_AUTHORITY_ADDRESS");
  const previousRegistry = process.env.PREVIOUS_REGISTRY_ADDRESS?.trim() || hre.ethers.ZeroAddress;
  if (!hre.ethers.isAddress(previousRegistry)) throw new Error("PREVIOUS_REGISTRY_ADDRESS must be a valid address when provided.");

  const previousDirectory = process.env.PREVIOUS_DIRECTORY_ADDRESS?.trim() || hre.ethers.ZeroAddress;
  if (!hre.ethers.isAddress(previousDirectory)) throw new Error("PREVIOUS_DIRECTORY_ADDRESS must be a valid address when provided.");
  const Directory = await hre.ethers.getContractFactory("AccountKeyDirectoryV2");
  const directory = await Directory.deploy(bootstrapAuthority, recoveryAuthority, previousDirectory);
  await directory.waitForDeployment();

  const Registry = await hre.ethers.getContractFactory("DigitalOwnershipRegistryV2");
  const registry = await Registry.deploy(await directory.getAddress(), previousRegistry);
  await registry.waitForDeployment();

  console.log(JSON.stringify({
    network: hre.network.name,
    chainId: Number((await hre.ethers.provider.getNetwork()).chainId),
    accountKeyDirectory: await directory.getAddress(),
    registry: await registry.getAddress(),
    bootstrapAuthority,
    recoveryAuthority,
    previousDirectory: hre.ethers.getAddress(previousDirectory),
    previousRegistry: hre.ethers.getAddress(previousRegistry),
  }, null, 2));
}

main().catch((error) => { console.error(error); process.exitCode = 1; });

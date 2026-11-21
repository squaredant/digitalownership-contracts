require("dotenv").config();
const { ethers } = require("ethers");
const { DEPLOY_NETWORKS } = require("./networkConfig");

const networkName = process.argv[2];
const networkConfig = DEPLOY_NETWORKS[networkName];

if (!networkConfig) {
  console.error(`Unknown network "${networkName}".`);
  console.error(`Known networks: ${Object.keys(DEPLOY_NETWORKS).join(", ")}`);
  process.exit(2);
}

const required = [networkConfig.rpcEnv, networkConfig.privateKeyEnv];
const missing = required.filter((name) => !process.env[name]);
if (missing.length) {
  console.error(`Cannot use Hardhat network "${networkName}" because these .env values are missing:`);
  for (const name of missing) {
    console.error(`  - ${name}`);
  }
  console.error("");
  console.error("Create or edit the root .env file. Start from:");
  console.error("  cp .env.example .env");
  process.exit(2);
}

const keyName = networkConfig.privateKeyEnv;
const privateKey = process.env[keyName] || "";
if (!/^0x[0-9a-fA-F]{64}$/.test(privateKey)) {
  console.error(`${keyName} must be a 32-byte hex private key with a 0x prefix.`);
  console.error("If MetaMask shows a key without 0x, add 0x in front of it in .env.");
  process.exit(2);
}

async function validateChainId() {
  const rpcEnv = networkConfig.rpcEnv;
  const expectedChainId = networkConfig.chainId;
  const provider = new ethers.JsonRpcProvider(process.env[rpcEnv]);
  const network = await provider.getNetwork();

  if (network.chainId !== expectedChainId) {
    console.error(`The ${rpcEnv} RPC points to chain id ${network.chainId}, but "${networkName}" expects ${expectedChainId}.`);
    console.error("Check the RPC URL in the root .env before deploying.");
    process.exit(2);
  }
}

validateChainId().catch((err) => {
  console.error(`Could not validate ${networkName} RPC endpoint: ${err.message}`);
  process.exit(2);
});

const fs = require("node:fs");
const path = require("node:path");

const contracts = [
  ["AccountKeyDirectoryV2", "contracts/AccountKeyDirectoryV2.sol"],
  ["DigitalOwnershipRegistryV2", "contracts/DigitalOwnershipRegistryV2.sol"],
];

const root = path.resolve(__dirname, "..");
const abiDirectory = path.join(root, "abi");
fs.mkdirSync(abiDirectory, { recursive: true });

for (const [contractName, sourceName] of contracts) {
  const artifactPath = path.join(root, "artifacts", sourceName, `${contractName}.json`);
  const artifact = JSON.parse(fs.readFileSync(artifactPath, "utf8"));
  const output = {
    schema: "digitalownership-contract-abi-v1",
    contractName,
    sourceName,
    compiler: artifact._format ? "hardhat" : "unknown",
    abi: artifact.abi,
  };
  fs.writeFileSync(
    path.join(abiDirectory, `${contractName}.json`),
    `${JSON.stringify(output, null, 2)}\n`,
  );
}

console.log(`Wrote ${contracts.length} ABI files to ${path.relative(root, abiDirectory)}.`);

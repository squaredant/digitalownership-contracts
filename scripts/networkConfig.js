const DEPLOY_NETWORKS = {
  sepolia: {
    rpcEnv: "SEPOLIA_ENDPOINT",
    privateKeyEnv: "PRIVATE_KEY",
    chainId: 11155111n,
  },
  arbitrumSepolia: {
    rpcEnv: "ARBITRUM_SEPOLIA_ENDPOINT",
    privateKeyEnv: "PRIVATE_KEY_ARB",
    chainId: 421614n,
  },
  arbitrum: {
    rpcEnv: "ARBITRUM_ENDPOINT",
    privateKeyEnv: "PRIVATE_KEY_ARB",
    chainId: 42161n,
    gasPrice: 1000000000,
  },
};

function configuredHardhatNetworks(env = process.env) {
  return Object.fromEntries(
    Object.entries(DEPLOY_NETWORKS)
      .map(([name, config]) => {
        const url = env[config.rpcEnv];
        const privateKey = env[config.privateKeyEnv];
        if (!url || !privateKey) return [name, undefined];

        return [
          name,
          {
            url,
            accounts: [privateKey],
            chainId: Number(config.chainId),
            ...(config.gasPrice ? { gasPrice: config.gasPrice } : {}),
          },
        ];
      })
      .filter(([, value]) => value),
  );
}

module.exports = {
  DEPLOY_NETWORKS,
  configuredHardhatNetworks,
};

# DigitalOwnership contracts

Canonical Solidity source, generated ABI artifacts, deployment manifests, and
protocol data dictionaries for DigitalOwnership V2.

This repository is intentionally narrow. It does not contain application
accounts, payment/credit logic, browser key storage, WordPress code, or CLI
workflows. Those clients consume a pinned contract release and the deployment
manifest for their network.

## Contents

| Path | Purpose |
| --- | --- |
| [`contracts/`](contracts/) | Solidity source and the canonical contract data dictionaries. |
| [`abi/`](abi/) | Generated public ABI JSON, committed with each release. |
| [`test/`](test/) | Unit tests for key lifecycle and V2 registration authorization. |
| [`test-vectors/`](test-vectors/) | Deterministic V2 EIP-712 and request test vectors. |
| [`deployments/`](deployments/) | Versioned network addresses and predecessor/successor relationships. |
| [`docs/RELEASE-POLICY.md`](docs/RELEASE-POLICY.md) | Rules for immutable public contract releases. |

## Protocol roles

```mermaid
flowchart LR
    A[Approval device] -->|authorizes device lifecycle| D[AccountKeyDirectoryV2]
    P[Pipeline device] -->|signs exact file request| R[DigitalOwnershipRegistryV2]
    A -->|approves exact Pipeline request| R
    G[Delegated device] -->|signs unattended request| R
    R -->|checks current/historic role| D
```

`AccountKeyDirectoryV2` records public device-key lifecycle history.
`DigitalOwnershipRegistryV2` records file-fingerprint commitments only after
the required device signatures are valid. The file, plaintext email, private
keys, passphrases, account credentials, and credits are not contract data.

## Canonical references

- [AccountKeyDirectoryV2 data dictionary](contracts/AccountKeyDirectoryV2.data-dictionary.md)
- [DigitalOwnershipRegistryV2 data dictionary](contracts/DigitalOwnershipRegistryV2.data-dictionary.md)
- [Release policy](docs/RELEASE-POLICY.md)
- [Pilot candidate build record](docs/PILOT-BUILD.md)
- [Arbitrum One production deployment manifest](deployments/arbitrum-one.json)
- [Earlier Arbitrum Sepolia staging manifest](deployments/arbitrum-sepolia.json)

## Build and test

```bash
npm ci
npm run compile
npm run build:abi
npm test
```

To deploy a fresh staging pair, copy `.env.example` to `.env`, provide the
required values, then run:

```bash
npm run deploy:v2:arbitrum-sepolia
```

Deployment is an operator action. Review constructor authorities, ownership,
explorer verification, and the release policy before broadcasting.

## Connect an application

If you use the DigitalOwnership CLI or WordPress plugin to register files,
connect it to the production DigitalOwnership service. The service supplies
the active contract addresses.

If your application reads the blockchain directly, use the
[Arbitrum One deployment manifest](deployments/arbitrum-one.json). It lists
chain ID `42161`, the Registry address for registration records, and the
Directory address for device authorization. For older evidence, use the
contract addresses recorded in its receipt.

Use the ABI from [the deployed source release](https://github.com/squaredant/digitalownership-contracts/tree/v2.0.0-rc.1/abi).
An ABI tells your application how to call a contract and read its response.
Referencing the exact release keeps that interface tied to the deployed
contract build.

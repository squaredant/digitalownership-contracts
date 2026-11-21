# `DigitalOwnershipRegistryV2` data dictionary

Source: [`DigitalOwnershipRegistryV2.sol`](DigitalOwnershipRegistryV2.sol).  
Purpose: immutable V2 timestamp registration of a file-fingerprint commitment
after an authorized device key signs the registration intent.

## Core inputs

| Item | Meaning |
| --- | --- |
| `sourceFingerprintCommitment` | `keccak256` of the lowercase 128-character SHA-512 file fingerprint. The original file and SHA-512 string are not stored by the contract. |
| `emailClaimHash` | Deterministic, non-plaintext email account claim used to derive the same registry key during independent verification. |
| `deviceAddress` | Active pipeline or delegated device address that signed the request. |
| `nonce` | One sequential registration nonce per device address. |
| `deadline` | Unix timestamp after which this signature cannot register. |

## Structs

| Struct / field | Meaning |
| --- | --- |
| `RegistrationRequest.sourceFingerprintCommitment` | File fingerprint commitment supplied to the contract and signed by the device. |
| `RegistrationRequest.emailClaimHash` | Deterministic email claim supplied to the contract and signed by the device. |
| `RegistrationRequest.deviceAddress` | Expected EIP-712 signature signer. |
| `RegistrationRequest.nonce` | Expected next nonce for that device. |
| `RegistrationRequest.deadline` | Request-expiry timestamp. |
| `Registration.emailClaimHash` | Email claim associated with the stored registry key. |
| `Registration.deviceAddress` | Authorized device address recovered from the accepted signature. |
| `Registration.approvalDeviceAddress` | Separate approval device for an account-approved pipeline registration; zero for delegated automation. |
| `Registration.accountEpoch` | Directory recovery epoch that was active when the registration was accepted. It enables later historic authorization checks after key rotation or recovery. |
| `Registration.registeredAt` | Block timestamp at successful registration. |
| `Registration.authorizationMode` | `1` = delegated automation; `2` = separate account approval. |
| `Registration.exists` | Whether the registry key exists. |

## Persistent variables

| Variable | Visibility | Meaning |
| --- | --- | --- |
| `VERSION` | `public constant` | Contract protocol version string: `"2"`. |
| `accountKeyDirectory` | `public immutable` | `AccountKeyDirectoryV2` contract used to check required pipeline, delegated, and approval roles. |
| `registrations[registryKey]` | `private` | Stored V2 registration; read through `getRegistration` or `isRegistered`. |
| `nonces[deviceAddress]` | `private` | Next registration nonce for the device; read through `nextNonce`. |
| `retired` | `public` | Whether new V2 registrations are permanently disabled. Historical reads remain available. |
| `previousRegistry` | `public immutable` | Optional predecessor registry address for an explicitly managed contract lifecycle. |
| `nextRegistry` | `public` | Owner-declared successor registry address. |
| `owner` | inherited `public` | Owner allowed to set a successor and retire this registry. It cannot alter existing registrations. |

## EIP-712 and registry-key constants

| Constant | Meaning |
| --- | --- |
| `REGISTRATION_TYPEHASH` | Typed message definition for `Registration(...)`; the device signs this exact request. |
| `ACCOUNT_APPROVAL_TYPEHASH` | Typed message definition for a separate approval device, binding it to the exact pipeline request. |
| `REGISTRY_KEY_TYPEHASH` | Domain-separated derivation label for the permanent registry key. |

The EIP-712 domain is `DigitalOwnershipRegistry`, version `2`, plus chain ID
and this contract address. A signature cannot be replayed on another chain or
another registry address.

## Functions

| Function | Authorization | Effect / result |
| --- | --- | --- |
| `registerWithDeviceSignature(request, deviceSignature)` | Valid signature from an active `Delegated` device | Registers explicit unattended automation. A `Pipeline` device is rejected with `ApprovalRequired`. |
| `registerWithAccountApproval(request, pipelineSignature, approvalSignature)` | Valid signatures from distinct active `Pipeline` and `Approval` devices | Verifies both exact signatures, consumes the pipeline nonce, and records both devices plus the current account epoch. |
| `registryKey(sourceFingerprintCommitment, emailClaimHash)` | None | Pure deterministic derivation of the V2 registry key. Device rotation does not change this key. |
| `getRegistration(registryKey)` | None | Returns stored `Registration`; reverts with `NotRegistered` if absent. |
| `isRegistered(registryKey)` | None | Returns whether a registry key exists. |
| `nextNonce(deviceAddress)` | None | Returns the nonce required for the device's next registration. |
| `version()` | None | Returns `"2"`. |
| `setNextRegistry(nextRegistry)` | Owner only | Declares a successor registry; does not retire this registry. |
| `retire(nextRegistry)` | Owner only | Declares successor and permanently prevents new registrations. |
| `owner()`, `transferOwnership()`, `renounceOwnership()` | Inherited `Ownable` | Standard owner inspection and ownership changes. Renouncing ownership would make lifecycle management impossible and should not be used operationally. |
| `accountKeyDirectory()`, `retired()`, `previousRegistry()`, `nextRegistry()`, `VERSION()` | Generated public getters | Read the associated directory, lifecycle state, and protocol version. |
| `eip712Domain()` | Inherited EIP-712 | Returns EIP-712 domain metadata. |

## Events

| Event | Meaning |
| --- | --- |
| `DocumentRegistered` | A registry key was timestamped. Indexed fields are registry key, email claim hash, and pipeline/delegated device; approval device and authorization mode are event data. |
| `NextRegistrySet` | Owner declared a successor registry. |
| `RegistryRetired` | Owner permanently stopped new registrations and named the successor. |
| `OwnershipTransferred` | Inherited event for an owner change. |

## Errors

| Error | Reason |
| --- | --- |
| `EmptyFingerprintCommitment` | File commitment is zero. |
| `EmptyEmailClaimHash` | Email claim is zero. |
| `InvalidDeviceAddress` | Device address is zero. |
| `InvalidSignature` | Signature does not recover to the stated device address for this exact request/domain. |
| `InactiveDeviceKey` | Directory says the key is absent, expired, revoked, or in an earlier recovery epoch. |
| `InactiveApprovalKey` | The distinct approval signer is not an active approval device for this claim. |
| `ApprovalRequired` | An approval-required pipeline tried the unattended delegated path. |
| `ExpiredRequest` | Signature deadline is zero or passed. |
| `InvalidNonce(expected, received)` | Registration is replayed, skipped, or out of order for the device. |
| `AlreadyRegistered` | File/email V2 registry key is already timestamped. |
| `NotRegistered` | Requested registry key has no record. |
| `RegistryIsRetired` | Attempted a new registration after retirement. |
| `InvalidRegistry` | Directory constructor input is zero or owner tried to make this registry its own successor. |
| `OwnableUnauthorizedAccount` | Inherited `Ownable` error when a non-owner attempts lifecycle management. |

## Non-goals

The registry does not store files, raw email addresses, client private keys,
credits, payment information, or relayer keys. It does not decide legal
copyright ownership; it records cryptographic registration evidence.

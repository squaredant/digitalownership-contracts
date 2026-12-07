# `AccountKeyDirectoryV2` data dictionary

Source: [`AccountKeyDirectoryV2.sol`](AccountKeyDirectoryV2.sol).  
Purpose: public, append-only authorization history for V2 device signing keys.
It stores no raw email address, file, filename, or document fingerprint.

## Input identity

| Item | Meaning |
| --- | --- |
| `emailClaimHash` | `keccak256("digitalownership-email-v2:email:" + lowercase email)`. This is the deterministic public pseudonym for an email account. |
| `deviceAddress` | Ethereum address derived from a client-held `secp256k1` device key. |
| `deadline` | Unix timestamp after which a signed lifecycle request is invalid. |
| `nonce` | One sequential counter per `emailClaimHash`; prevents replay of lifecycle signatures. |

## Structs

| Struct / field | Meaning |
| --- | --- |
| `KeyRecord.activeFrom` | Block timestamp from which the key was active. |
| `KeyRecord.expiresAt` | Planned expiry timestamp; `0` means no planned expiry. A key is inactive at or after a non-zero expiry. |
| `KeyRecord.revokedAt` | Revocation timestamp; `0` means not revoked. |
| `KeyRecord.accountEpoch` | Account recovery generation that created this key. A recovery increments the current epoch and makes earlier-epoch keys inactive for future actions. |
| `KeyRecord.role` | Immutable capability: `1` = `Approval`, `2` = approval-required `Pipeline`, `3` = explicitly `Delegated` automation. `0` is reserved and invalid. |
| `KeyRecord.exists` | Whether this address was ever added for this email claim. |
| `InitialKeyEnrollment` | First-key request: claim, new device, expiry, lifecycle nonce, and deadline. |
| `KeyAddition` | Replacement/additional-key request: claim, active approval device, new device, expiry, immutable role, lifecycle nonce, and deadline. |
| `KeyRevocation` | Revocation request: claim, active authorizing device, device being revoked, lifecycle nonce, and deadline. |
| `AccountRecovery` | Exceptional recovery request: claim, new device, expiry, lifecycle nonce, and deadline. |

## Persistent variables

| Variable | Visibility | Meaning |
| --- | --- | --- |
| `bootstrapAuthority` | `public` | Address allowed to approve only an account's first device key after the service has verified the account email. The owner may rotate it only until `authoritiesLocked` is true. |
| `recoveryAuthority` | `public` | Address allowed to approve exceptional account recovery. It is separate from the bootstrap authority and relayer. The owner may rotate it only until `authoritiesLocked` is true. |
| `authoritiesLocked` | `public` | Irreversible authority-rotation lock. Once true, `setBootstrapAuthority` and `setRecoveryAuthority` always revert; directory ownership remains only for succession and retirement. |
| `retired` | `public` | Whether new key-lifecycle writes are permanently disabled. Historical reads remain available. |
| `previousDirectory` | `public immutable` | Optional predecessor key-directory address in an explicitly managed directory lifecycle. |
| `nextDirectory` | `public` | Owner-declared successor key-directory address. |
| `owner` | inherited `public` | Owner allowed to name a successor and retire this directory. |
| `keyRecords[emailClaimHash][deviceAddress]` | `private` | `KeyRecord` for one account pseudonym/device pair. Read through `keyRecord`. |
| `initializedAccounts[emailClaimHash]` | `private` | Prevents a second initial-key enrolment for the same claim. |
| `epochs[emailClaimHash]` | `private` | Current account recovery epoch. Read through `accountEpoch`. |
| `epochStartedAt[emailClaimHash][epoch]` | `private` | Start timestamp for an account recovery epoch. |
| `epochEndedAt[emailClaimHash][epoch]` | `private` | End timestamp for an account recovery epoch; `0` means current. |
| `nonces[emailClaimHash]` | `private` | Next lifecycle nonce for the claim. Read through `nextNonce`. |
| `assignedDeviceAddresses[deviceAddress]` | `private` | Prevents one device address being reassigned to any other account or reused after key retirement. |
| `assignedAuthorityAddresses[authorityAddress]` | `private` | Permanently reserves every current or former bootstrap/recovery authority address so it cannot later become a device key. |

## EIP-712 type hashes

The private constants below identify the exact typed message being signed. Their
separate names prevent a valid signature for one action being replayed as a
different action.

| Constant | Required signer |
| --- | --- |
| `INITIAL_KEY_ENROLLMENT_TYPEHASH` | Proposed first device key. |
| `INITIAL_KEY_AUTHORIZATION_TYPEHASH` | `bootstrapAuthority`. |
| `KEY_ADDITION_TYPEHASH` | Existing active device key. |
| `NEW_KEY_POSSESSION_TYPEHASH` | Proposed additional/replacement device key. |
| `KEY_REVOCATION_TYPEHASH` | Existing active device key. |
| `RECOVERY_KEY_POSSESSION_TYPEHASH` | Proposed recovery device key. |
| `ACCOUNT_RECOVERY_AUTHORIZATION_TYPEHASH` | `recoveryAuthority`. |

The EIP-712 domain is `DigitalOwnershipAccountKeyDirectory`, version `2`, plus
the chain ID and this contract address.

## Write functions

| Function | Who authorizes it | Effect |
| --- | --- | --- |
| `enrollInitialKey(request, deviceSignature, bootstrapAuthoritySignature)` | New device plus bootstrap authority | Creates epoch 1 and adds the first device key. It can run once per email claim. |
| `addKey(request, authorizingDeviceSignature, newDevicePossessionSignature)` | Active approval device plus proposed device | Adds a new device key in the current epoch with an immutable role. It does not revoke the old key automatically. |
| `revokeKey(request, authorizingDeviceSignature)` | Target key itself, or an active approval device | Marks the target active key revoked immediately. |
| `recoverAccount(request, newDevicePossessionSignature, recoveryAuthoritySignature)` | New device plus recovery authority | Creates a new epoch and adds a recovery key. All keys from earlier epochs become inactive for future actions. |
| `setBootstrapAuthority(newAuthority)` | Owner only, before authority lock | Rotates the bootstrap authority during a controlled custody transition. The new address cannot be a device address, previous authority, or the recovery authority. |
| `setRecoveryAuthority(newAuthority)` | Owner only, before authority lock | Rotates the recovery authority during a controlled custody transition. The new address cannot be a device address, previous authority, or the bootstrap authority. |
| `lockAuthorities()` | Owner only | Irreversibly disables both authority-rotation functions. This should be called only after the final dedicated authority addresses are verified. |
| `setNextDirectory(nextDirectory)` | Owner only | Declares a successor directory; does not retire this one. |
| `retire(nextDirectory)` | Owner only | Declares successor and permanently disables all future key-lifecycle writes. |
| `owner()`, `transferOwnership()`, `renounceOwnership()` | Inherited `Ownable` | Standard owner operations. Production ownership should be a Safe multisig; renouncing ownership would make lifecycle management impossible. |

All write functions may be submitted by any Ethereum account; transaction sender
is not the authorization mechanism. The required EIP-712 signatures are.

## Read functions

| Function | Returns |
| --- | --- |
| `isActive(emailClaimHash, deviceAddress)` | `true` only when the record exists, belongs to the current epoch, has started, is not revoked, and has not expired. |
| `isActiveWithRole(emailClaimHash, deviceAddress, expectedRole)` | Whether a currently active device has the requested immutable role. |
| `keyRecord(emailClaimHash, deviceAddress)` | Full `KeyRecord` for historical inspection. |
| `accountEpoch(emailClaimHash)` | Current recovery epoch. |
| `epochWindow(emailClaimHash, epoch)` | Start and end timestamps for a recovery epoch. |
| `wasActiveAt(emailClaimHash, deviceAddress, epoch, timestamp)` | Whether the device was authorized at a specified historic timestamp and epoch. It remains available after retirement. |
| `wasActiveWithRoleAt(emailClaimHash, deviceAddress, epoch, timestamp, expectedRole)` | Historical authorization check including the immutable role. |
| `nextNonce(emailClaimHash)` | Next required lifecycle nonce. |
| `bootstrapAuthority()` | Current bootstrap authority address. |
| `recoveryAuthority()` | Current recovery authority address. |
| `authoritiesLocked()` | Whether bootstrap/recovery authority rotation has been permanently disabled. |
| `retired()`, `previousDirectory()`, `nextDirectory()` | Directory lifecycle state. |
| `eip712Domain()` | Inherited EIP-712 domain metadata. |

## Events

| Event | Meaning |
| --- | --- |
| `InitialKeyAdded` | First device key was added for an email claim. |
| `KeyAdded` | An active device authorized another device key. |
| `KeyRevoked` | A device key was revoked by an active device. |
| `AccountRecovered` | Recovery authority created a new account epoch and recovery device key. |
| `NextDirectorySet` | Owner declared a successor key directory. |
| `DirectoryRetired` | Owner permanently stopped new key-lifecycle writes and named a successor. |
| `BootstrapAuthoritySet` | Owner rotated the bootstrap authority before the irreversible lock. |
| `RecoveryAuthoritySet` | Owner rotated the recovery authority before the irreversible lock. |
| `AuthoritiesLocked` | Owner permanently disabled future bootstrap/recovery authority rotation. |
| `OwnershipTransferred` | Inherited event for an owner change. |

## Errors

| Error | Reason |
| --- | --- |
| `EmptyEmailClaimHash` | Caller supplied zero claim hash. |
| `InvalidDeviceAddress` | Device or authority address is zero or an authority address was proposed as a device key. |
| `InvalidKeyExpiry` | Expiry is already reached. |
| `ExpiredRequest` | Lifecycle signature deadline is zero or passed. |
| `InvalidNonce(expected, received)` | Lifecycle request is replayed, skipped, or out of order. |
| `InvalidSignature` | Required signer did not sign the exact EIP-712 request. |
| `AccountAlreadyInitialized` | A first device key already exists or existed for the claim. |
| `DeviceKeyAlreadyAssigned` | Device address was previously used by an account. |
| `InactiveDeviceKey` | A required active authorizing/target key is absent, expired, revoked, or from an old epoch. |
| `InactiveApprovalKey` | A cross-device lifecycle action was not authorized by an active approval device. |
| `InvalidDeviceRole` | A proposed device used the reserved `None` role. |
| `InvalidKeyLifecycleRequest` | Recovery was requested for an account with no initial enrolment. |
| `DirectoryIsRetired` | Attempted a key-lifecycle write after directory retirement. |
| `InvalidDirectory` | Owner tried to make this directory its own successor. |
| `AuthorityUpdatesLocked` | Owner tried to rotate an authority after `lockAuthorities()` was called. |
| `OwnableUnauthorizedAccount` | Inherited `Ownable` error when a non-owner attempts directory lifecycle management. |

## Non-goals

The directory does not register documents, store credits, charge users, pay
gas, authenticate email by itself, or recover raw private keys.

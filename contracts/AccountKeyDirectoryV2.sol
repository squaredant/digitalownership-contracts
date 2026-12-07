// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title AccountKeyDirectoryV2
 * @notice Append-only public authorization history for V2 account device keys.
 * Raw email addresses are never accepted or stored: callers use emailClaimHash.
 */
contract AccountKeyDirectoryV2 is Ownable, EIP712 {
    using ECDSA for bytes32;

    /// @notice Immutable capability assigned to a device for its account epoch.
    /// @dev A role change requires a new device key and revocation of the old one.
    enum DeviceRole { None, Approval, Pipeline, Delegated }

    struct KeyRecord {
        uint64 activeFrom;
        uint64 expiresAt;
        uint64 revokedAt;
        uint32 accountEpoch;
        DeviceRole role;
        bool exists;
    }

    struct InitialKeyEnrollment {
        bytes32 emailClaimHash;
        address deviceAddress;
        uint64 expiresAt;
        uint256 nonce;
        uint64 deadline;
    }

    struct KeyAddition {
        bytes32 emailClaimHash;
        address authorizingDevice;
        address newDevice;
        uint64 newDeviceExpiresAt;
        DeviceRole role;
        uint256 nonce;
        uint64 deadline;
    }

    struct KeyRevocation {
        bytes32 emailClaimHash;
        address authorizingDevice;
        address deviceToRevoke;
        uint256 nonce;
        uint64 deadline;
    }

    struct AccountRecovery {
        bytes32 emailClaimHash;
        address newDevice;
        uint64 newDeviceExpiresAt;
        uint256 nonce;
        uint64 deadline;
    }

    bytes32 private constant INITIAL_KEY_ENROLLMENT_TYPEHASH = keccak256(
        "InitialKeyEnrollment(bytes32 emailClaimHash,address deviceAddress,uint64 expiresAt,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant INITIAL_KEY_AUTHORIZATION_TYPEHASH = keccak256(
        "InitialKeyAuthorization(bytes32 emailClaimHash,address deviceAddress,uint64 expiresAt,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant KEY_ADDITION_TYPEHASH = keccak256(
        "KeyAddition(bytes32 emailClaimHash,address authorizingDevice,address newDevice,uint64 newDeviceExpiresAt,uint8 role,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant NEW_KEY_POSSESSION_TYPEHASH = keccak256(
        "NewKeyPossession(bytes32 emailClaimHash,address authorizingDevice,address newDevice,uint64 newDeviceExpiresAt,uint8 role,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant KEY_REVOCATION_TYPEHASH = keccak256(
        "KeyRevocation(bytes32 emailClaimHash,address authorizingDevice,address deviceToRevoke,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant RECOVERY_KEY_POSSESSION_TYPEHASH = keccak256(
        "RecoveryKeyPossession(bytes32 emailClaimHash,address newDevice,uint64 newDeviceExpiresAt,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant ACCOUNT_RECOVERY_AUTHORIZATION_TYPEHASH = keccak256(
        "AccountRecoveryAuthorization(bytes32 emailClaimHash,address newDevice,uint64 newDeviceExpiresAt,uint256 nonce,uint64 deadline)"
    );

    /// @notice Signs first Approval-device enrolments until authority rotation is locked.
    /// @dev Mutable only during the controlled onboarding transition; see lockAuthorities().
    address public bootstrapAuthority;
    /// @notice Signs account-recovery authorizations until authority rotation is locked.
    /// @dev Mutable only during the controlled onboarding transition; see lockAuthorities().
    address public recoveryAuthority;
    /// @notice Once true, neither authority can ever be changed on this directory.
    bool public authoritiesLocked;
    bool public retired;
    address public immutable previousDirectory;
    address public nextDirectory;
    address public relayer;

    mapping(bytes32 => mapping(address => KeyRecord)) private keyRecords;
    mapping(bytes32 => bool) private initializedAccounts;
    mapping(bytes32 => uint32) private epochs;
    mapping(bytes32 => mapping(uint32 => uint64)) private epochStartedAt;
    mapping(bytes32 => mapping(uint32 => uint64)) private epochEndedAt;
    mapping(bytes32 => uint256) private nonces;
    mapping(address => bool) private assignedDeviceAddresses;
    mapping(address => bool) private assignedAuthorityAddresses;

    event InitialKeyAdded(bytes32 indexed emailClaimHash, address indexed deviceAddress, uint32 accountEpoch, DeviceRole role, uint64 activeFrom, uint64 expiresAt);
    event KeyAdded(bytes32 indexed emailClaimHash, address indexed deviceAddress, address indexed authorizedBy, uint32 accountEpoch, DeviceRole role, uint64 activeFrom, uint64 expiresAt);
    event KeyRevoked(bytes32 indexed emailClaimHash, address indexed deviceAddress, address indexed revokedBy, uint64 revokedAt);
    event AccountRecovered(bytes32 indexed emailClaimHash, address indexed newDeviceAddress, uint32 previousEpoch, uint32 newEpoch, uint64 recoveredAt, uint64 expiresAt);
    event NextDirectorySet(address indexed nextDirectory);
    event DirectoryRetired(address indexed nextDirectory);
    event BootstrapAuthoritySet(address indexed previousAuthority, address indexed newAuthority);
    event RecoveryAuthoritySet(address indexed previousAuthority, address indexed newAuthority);
    event AuthoritiesLocked(address indexed lockedBy);
    event RelayerUpdated(address indexed previousRelayer, address indexed newRelayer);

    error EmptyEmailClaimHash();
    error InvalidDeviceAddress();
    error InvalidKeyExpiry();
    error ExpiredRequest();
    error InvalidNonce(uint256 expected, uint256 received);
    error InvalidSignature();
    error AccountAlreadyInitialized();
    error DeviceKeyAlreadyAssigned();
    error InactiveDeviceKey();
    error InactiveApprovalKey();
    error InvalidDeviceRole();
    error InvalidKeyLifecycleRequest();
    error DirectoryIsRetired();
    error InvalidDirectory();
    error MustRetireBeforeRenouncingOwnership();
    error AuthorityUpdatesLocked();
    error InvalidRelayer();
    error UnauthorizedRelayer();

    constructor(address bootstrapAuthority_, address recoveryAuthority_, address previousDirectory_, address initialRelayer)
        Ownable(msg.sender)
        EIP712("DigitalOwnershipAccountKeyDirectory", "2")
    {
        if (bootstrapAuthority_ == address(0) || recoveryAuthority_ == address(0)) revert InvalidDeviceAddress();
        if (initialRelayer == address(0)) revert InvalidRelayer();
        bootstrapAuthority = bootstrapAuthority_;
        recoveryAuthority = recoveryAuthority_;
        assignedAuthorityAddresses[bootstrapAuthority_] = true;
        assignedAuthorityAddresses[recoveryAuthority_] = true;
        previousDirectory = previousDirectory_;
        relayer = initialRelayer;
        emit RelayerUpdated(address(0), initialRelayer);
    }

    modifier activeDirectory() {
        if (retired) revert DirectoryIsRetired();
        _;
    }

    modifier onlyRelayer() {
        if (msg.sender != relayer) revert UnauthorizedRelayer();
        _;
    }

    function setRelayer(address newRelayer) external onlyOwner activeDirectory {
        if (newRelayer == address(0)) revert InvalidRelayer();
        emit RelayerUpdated(relayer, newRelayer);
        relayer = newRelayer;
    }

    function enrollInitialKey(
        InitialKeyEnrollment calldata request,
        bytes calldata deviceSignature,
        bytes calldata bootstrapAuthoritySignature
    ) external activeDirectory onlyRelayer {
        if (initializedAccounts[request.emailClaimHash]) revert AccountAlreadyInitialized();
        _validateAccountAndNewDevice(request.emailClaimHash, request.deviceAddress, request.expiresAt, request.deadline);
        _consumeNonce(request.emailClaimHash, request.nonce);

        bytes32 deviceDigest = _hashTypedDataV4(keccak256(abi.encode(
            INITIAL_KEY_ENROLLMENT_TYPEHASH, request.emailClaimHash, request.deviceAddress, request.expiresAt, request.nonce, request.deadline
        )));
        bytes32 authorityDigest = _hashTypedDataV4(keccak256(abi.encode(
            INITIAL_KEY_AUTHORIZATION_TYPEHASH, request.emailClaimHash, request.deviceAddress, request.expiresAt, request.nonce, request.deadline
        )));
        if (deviceDigest.recover(deviceSignature) != request.deviceAddress || authorityDigest.recover(bootstrapAuthoritySignature) != bootstrapAuthority) revert InvalidSignature();

        initializedAccounts[request.emailClaimHash] = true;
        epochs[request.emailClaimHash] = 1;
        epochStartedAt[request.emailClaimHash][1] = uint64(block.timestamp);
        _addKey(request.emailClaimHash, request.deviceAddress, request.expiresAt, address(0), DeviceRole.Approval);
        emit InitialKeyAdded(request.emailClaimHash, request.deviceAddress, 1, DeviceRole.Approval, uint64(block.timestamp), request.expiresAt);
    }

    function addKey(KeyAddition calldata request, bytes calldata authorizingDeviceSignature, bytes calldata newDevicePossessionSignature) external activeDirectory onlyRelayer {
        _validateDeadline(request.deadline);
        if (!isActiveWithRole(request.emailClaimHash, request.authorizingDevice, uint8(DeviceRole.Approval)) || request.authorizingDevice == request.newDevice) revert InactiveApprovalKey();
        if (request.role == DeviceRole.None) revert InvalidDeviceRole();
        _validateNewDevice(request.newDevice, request.newDeviceExpiresAt);
        _consumeNonce(request.emailClaimHash, request.nonce);

        bytes32 authorizationDigest = _hashTypedDataV4(keccak256(abi.encode(
            KEY_ADDITION_TYPEHASH, request.emailClaimHash, request.authorizingDevice, request.newDevice, request.newDeviceExpiresAt, request.role, request.nonce, request.deadline
        )));
        bytes32 possessionDigest = _hashTypedDataV4(keccak256(abi.encode(
            NEW_KEY_POSSESSION_TYPEHASH, request.emailClaimHash, request.authorizingDevice, request.newDevice, request.newDeviceExpiresAt, request.role, request.nonce, request.deadline
        )));
        if (authorizationDigest.recover(authorizingDeviceSignature) != request.authorizingDevice || possessionDigest.recover(newDevicePossessionSignature) != request.newDevice) revert InvalidSignature();
        _addKey(request.emailClaimHash, request.newDevice, request.newDeviceExpiresAt, request.authorizingDevice, request.role);
    }

    function revokeKey(KeyRevocation calldata request, bytes calldata authorizingDeviceSignature) external activeDirectory onlyRelayer {
        _validateDeadline(request.deadline);
        if (!isActive(request.emailClaimHash, request.authorizingDevice) || !isActive(request.emailClaimHash, request.deviceToRevoke)) revert InactiveDeviceKey();
        if (request.authorizingDevice != request.deviceToRevoke && !isActiveWithRole(request.emailClaimHash, request.authorizingDevice, uint8(DeviceRole.Approval))) revert InactiveApprovalKey();
        _consumeNonce(request.emailClaimHash, request.nonce);
        bytes32 digest = _hashTypedDataV4(keccak256(abi.encode(
            KEY_REVOCATION_TYPEHASH, request.emailClaimHash, request.authorizingDevice, request.deviceToRevoke, request.nonce, request.deadline
        )));
        if (digest.recover(authorizingDeviceSignature) != request.authorizingDevice) revert InvalidSignature();
        keyRecords[request.emailClaimHash][request.deviceToRevoke].revokedAt = uint64(block.timestamp);
        emit KeyRevoked(request.emailClaimHash, request.deviceToRevoke, request.authorizingDevice, uint64(block.timestamp));
    }

    function recoverAccount(AccountRecovery calldata request, bytes calldata newDevicePossessionSignature, bytes calldata recoveryAuthoritySignature) external activeDirectory onlyRelayer {
        _validateAccountAndNewDevice(request.emailClaimHash, request.newDevice, request.newDeviceExpiresAt, request.deadline);
        if (!initializedAccounts[request.emailClaimHash]) revert InvalidKeyLifecycleRequest();
        _consumeNonce(request.emailClaimHash, request.nonce);
        bytes32 possessionDigest = _hashTypedDataV4(keccak256(abi.encode(
            RECOVERY_KEY_POSSESSION_TYPEHASH, request.emailClaimHash, request.newDevice, request.newDeviceExpiresAt, request.nonce, request.deadline
        )));
        bytes32 authorityDigest = _hashTypedDataV4(keccak256(abi.encode(
            ACCOUNT_RECOVERY_AUTHORIZATION_TYPEHASH, request.emailClaimHash, request.newDevice, request.newDeviceExpiresAt, request.nonce, request.deadline
        )));
        if (possessionDigest.recover(newDevicePossessionSignature) != request.newDevice || authorityDigest.recover(recoveryAuthoritySignature) != recoveryAuthority) revert InvalidSignature();
        uint32 previousEpoch = epochs[request.emailClaimHash];
        uint32 newEpoch = previousEpoch + 1;
        epochEndedAt[request.emailClaimHash][previousEpoch] = uint64(block.timestamp);
        epochs[request.emailClaimHash] = newEpoch;
        epochStartedAt[request.emailClaimHash][newEpoch] = uint64(block.timestamp);
        _addKey(request.emailClaimHash, request.newDevice, request.newDeviceExpiresAt, address(0), DeviceRole.Approval);
        emit AccountRecovered(request.emailClaimHash, request.newDevice, previousEpoch, newEpoch, uint64(block.timestamp), request.newDeviceExpiresAt);
    }

    function isActive(bytes32 emailClaimHash, address deviceAddress) public view returns (bool) {
        if (retired) return false;
        KeyRecord memory record = keyRecords[emailClaimHash][deviceAddress];
        return record.exists
            && record.accountEpoch == epochs[emailClaimHash]
            && record.activeFrom <= block.timestamp
            && record.revokedAt == 0
            && (record.expiresAt == 0 || block.timestamp < record.expiresAt);
    }

    function isActiveWithRole(bytes32 emailClaimHash, address deviceAddress, uint8 expectedRole) public view returns (bool) {
        return isActive(emailClaimHash, deviceAddress) && uint8(keyRecords[emailClaimHash][deviceAddress].role) == expectedRole;
    }

    /**
     * @notice Historical authorization check for evidence already recorded by a registry.
     * @dev Deliberately remains readable after retirement: retirement stops future actions,
     *      not inspection of prior evidence.
     */
    function wasActiveAt(bytes32 emailClaimHash, address deviceAddress, uint32 accountEpoch_, uint64 timestamp) public view returns (bool) {
        KeyRecord memory record = keyRecords[emailClaimHash][deviceAddress];
        uint64 epochStart = epochStartedAt[emailClaimHash][accountEpoch_];
        uint64 epochEnd = epochEndedAt[emailClaimHash][accountEpoch_];
        return record.exists
            && record.accountEpoch == accountEpoch_
            && epochStart != 0
            && epochStart <= timestamp
            && (epochEnd == 0 || timestamp <= epochEnd)
            && record.activeFrom <= timestamp
            && (record.revokedAt == 0 || timestamp <= record.revokedAt)
            && (record.expiresAt == 0 || timestamp < record.expiresAt);
    }

    function wasActiveWithRoleAt(bytes32 emailClaimHash, address deviceAddress, uint32 accountEpoch_, uint64 timestamp, uint8 expectedRole) public view returns (bool) {
        return wasActiveAt(emailClaimHash, deviceAddress, accountEpoch_, timestamp) && uint8(keyRecords[emailClaimHash][deviceAddress].role) == expectedRole;
    }

    function keyRecord(bytes32 emailClaimHash, address deviceAddress) external view returns (KeyRecord memory) { return keyRecords[emailClaimHash][deviceAddress]; }
    function accountEpoch(bytes32 emailClaimHash) external view returns (uint32) { return epochs[emailClaimHash]; }
    function epochWindow(bytes32 emailClaimHash, uint32 accountEpoch_) external view returns (uint64 startedAt, uint64 endedAt) { return (epochStartedAt[emailClaimHash][accountEpoch_], epochEndedAt[emailClaimHash][accountEpoch_]); }
    function nextNonce(bytes32 emailClaimHash) external view returns (uint256) { return nonces[emailClaimHash]; }

    function setNextDirectory(address nextDirectory_) public onlyOwner {
        if (nextDirectory_ == address(this)) revert InvalidDirectory();
        nextDirectory = nextDirectory_;
        emit NextDirectorySet(nextDirectory_);
    }

    /**
     * @notice Replaces the first-device onboarding authority during the transition to dedicated custody.
     * @dev This capability is permanently disabled by lockAuthorities(). The replacement address must
     *      not have been used as a V2 device key or as either authority previously.
     */
    function setBootstrapAuthority(address newAuthority) external onlyOwner {
        _requireAuthorityUpdatesOpen();
        _setBootstrapAuthority(newAuthority);
    }

    /**
     * @notice Replaces the account-recovery authority during the transition to dedicated custody.
     * @dev This capability is permanently disabled by lockAuthorities().
     */
    function setRecoveryAuthority(address newAuthority) external onlyOwner {
        _requireAuthorityUpdatesOpen();
        _setRecoveryAuthority(newAuthority);
    }

    /**
     * @notice Permanently prevents further onboarding or recovery-authority rotation.
     * @dev Ownership remains available solely for directory succession and retirement.
     */
    function lockAuthorities() external onlyOwner {
        _requireAuthorityUpdatesOpen();
        authoritiesLocked = true;
        emit AuthoritiesLocked(msg.sender);
    }

    function retire(address nextDirectory_) external onlyOwner {
        if (retired) revert DirectoryIsRetired();
        if (nextDirectory_ == address(0)) revert InvalidDirectory();
        setNextDirectory(nextDirectory_);
        retired = true;
        emit DirectoryRetired(nextDirectory_);
    }

    function renounceOwnership() public override onlyOwner {
        if (!retired) revert MustRetireBeforeRenouncingOwnership();
        super.renounceOwnership();
    }

    function _addKey(bytes32 emailClaimHash, address deviceAddress, uint64 expiresAt, address authorizedBy, DeviceRole role) private {
        assignedDeviceAddresses[deviceAddress] = true;
        keyRecords[emailClaimHash][deviceAddress] = KeyRecord(uint64(block.timestamp), expiresAt, 0, epochs[emailClaimHash], role, true);
        if (authorizedBy != address(0)) emit KeyAdded(emailClaimHash, deviceAddress, authorizedBy, epochs[emailClaimHash], role, uint64(block.timestamp), expiresAt);
    }
    function _validateAccountAndNewDevice(bytes32 emailClaimHash, address deviceAddress, uint64 expiresAt, uint64 deadline) private view { if (emailClaimHash == bytes32(0)) revert EmptyEmailClaimHash(); _validateDeadline(deadline); _validateNewDevice(deviceAddress, expiresAt); }
    function _validateNewDevice(address deviceAddress, uint64 expiresAt) private view { if (deviceAddress == address(0) || assignedAuthorityAddresses[deviceAddress]) revert InvalidDeviceAddress(); if (assignedDeviceAddresses[deviceAddress]) revert DeviceKeyAlreadyAssigned(); if (expiresAt != 0 && expiresAt <= block.timestamp) revert InvalidKeyExpiry(); }
    function _validateDeadline(uint64 deadline) private view { if (deadline == 0 || block.timestamp > deadline) revert ExpiredRequest(); }
    function _consumeNonce(bytes32 emailClaimHash, uint256 nonce) private { uint256 expected = nonces[emailClaimHash]; if (nonce != expected) revert InvalidNonce(expected, nonce); nonces[emailClaimHash] = expected + 1; }
    function _requireAuthorityUpdatesOpen() private view { if (authoritiesLocked) revert AuthorityUpdatesLocked(); }
    function _setBootstrapAuthority(address newAuthority) private {
        if (newAuthority == address(0) || newAuthority == recoveryAuthority || assignedAuthorityAddresses[newAuthority] || assignedDeviceAddresses[newAuthority]) revert InvalidDeviceAddress();
        address previousAuthority = bootstrapAuthority;
        bootstrapAuthority = newAuthority;
        assignedAuthorityAddresses[newAuthority] = true;
        emit BootstrapAuthoritySet(previousAuthority, newAuthority);
    }
    function _setRecoveryAuthority(address newAuthority) private {
        if (newAuthority == address(0) || newAuthority == bootstrapAuthority || assignedAuthorityAddresses[newAuthority] || assignedDeviceAddresses[newAuthority]) revert InvalidDeviceAddress();
        address previousAuthority = recoveryAuthority;
        recoveryAuthority = newAuthority;
        assignedAuthorityAddresses[newAuthority] = true;
        emit RecoveryAuthoritySet(previousAuthority, newAuthority);
    }
}

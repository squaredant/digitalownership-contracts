// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import "./interfaces/IAccountKeyDirectoryV2.sol";

contract DigitalOwnershipRegistryV2 is Ownable, EIP712 {
    using ECDSA for bytes32;

    string public constant VERSION = "2";
    uint8 private constant ROLE_APPROVAL = 1;
    uint8 private constant ROLE_PIPELINE = 2;
    uint8 private constant ROLE_DELEGATED = 3;
    bytes32 private constant REGISTRATION_TYPEHASH = keccak256(
        "Registration(bytes32 sourceFingerprintCommitment,bytes32 emailClaimHash,address deviceAddress,uint256 nonce,uint64 deadline)"
    );
    bytes32 private constant REGISTRY_KEY_TYPEHASH = keccak256(
        "DigitalOwnershipRegistryV2.registrationKey(bytes32 sourceFingerprintCommitment,bytes32 emailClaimHash)"
    );
    bytes32 private constant ACCOUNT_APPROVAL_TYPEHASH = keccak256(
        "AccountApproval(bytes32 sourceFingerprintCommitment,bytes32 emailClaimHash,address pipelineDevice,uint256 pipelineNonce,uint64 deadline)"
    );

    enum AuthorizationMode { None, DelegatedDevice, AccountApproved }

    struct RegistrationRequest {
        bytes32 sourceFingerprintCommitment;
        bytes32 emailClaimHash;
        address deviceAddress;
        uint256 nonce;
        uint64 deadline;
    }

    struct Registration {
        bytes32 emailClaimHash;
        address deviceAddress;
        address approvalDeviceAddress;
        uint32 accountEpoch;
        uint64 registeredAt;
        AuthorizationMode authorizationMode;
        bool exists;
    }

    IAccountKeyDirectoryV2 public immutable accountKeyDirectory;
    mapping(bytes32 => Registration) private registrations;
    mapping(address => uint256) private nonces;
    bool public retired;
    address public immutable previousRegistry;
    address public nextRegistry;
    address public relayer;

    event DocumentRegistered(bytes32 indexed registryKey, bytes32 indexed emailClaimHash, address indexed deviceAddress, address approvalDeviceAddress, uint32 accountEpoch, uint64 registeredAt, AuthorizationMode authorizationMode);
    event NextRegistrySet(address indexed nextRegistry);
    event RegistryRetired(address indexed nextRegistry);
    event RelayerUpdated(address indexed previousRelayer, address indexed newRelayer);

    error EmptyFingerprintCommitment();
    error EmptyEmailClaimHash();
    error InvalidDeviceAddress();
    error InvalidSignature();
    error InactiveDeviceKey();
    error InactiveApprovalKey();
    error ApprovalRequired();
    error ExpiredRequest();
    error InvalidNonce(uint256 expected, uint256 received);
    error AlreadyRegistered();
    error NotRegistered();
    error RegistryIsRetired();
    error InvalidRegistry();
    error InvalidRelayer();
    error UnauthorizedRelayer();
    error MustRetireBeforeRenouncingOwnership();

    constructor(address accountKeyDirectory_, address previousRegistry_, address initialRelayer) Ownable(msg.sender) EIP712("DigitalOwnershipRegistry", "2") {
        if (accountKeyDirectory_ == address(0)) revert InvalidRegistry();
        if (initialRelayer == address(0)) revert InvalidRelayer();
        accountKeyDirectory = IAccountKeyDirectoryV2(accountKeyDirectory_);
        previousRegistry = previousRegistry_;
        relayer = initialRelayer;
        emit RelayerUpdated(address(0), initialRelayer);
    }

    function setRelayer(address newRelayer) external onlyOwner activeRegistry {
        if (newRelayer == address(0)) revert InvalidRelayer();
        emit RelayerUpdated(relayer, newRelayer);
        relayer = newRelayer;
    }

    modifier onlyRelayer() {
        if (msg.sender != relayer) revert UnauthorizedRelayer();
        _;
    }

    modifier activeRegistry() {
        if (retired) revert RegistryIsRetired();
        _;
    }

    function registerWithDeviceSignature(RegistrationRequest calldata request, bytes calldata deviceSignature) external activeRegistry onlyRelayer {
        _validateRequest(request, ROLE_DELEGATED);
        _validatePipelineSignature(request, deviceSignature);
        _recordRegistration(request, address(0), AuthorizationMode.DelegatedDevice);
    }

    /// @notice Registers a pipeline-signed request only after a separate account approval device signs that exact request.
    function registerWithAccountApproval(RegistrationRequest calldata request, bytes calldata pipelineSignature, bytes calldata approvalSignature) external activeRegistry onlyRelayer {
        _validateRequest(request, ROLE_PIPELINE);
        _validatePipelineSignature(request, pipelineSignature);
        bytes32 approvalDigest = _hashTypedDataV4(keccak256(abi.encode(
            ACCOUNT_APPROVAL_TYPEHASH,
            request.sourceFingerprintCommitment,
            request.emailClaimHash,
            request.deviceAddress,
            request.nonce,
            request.deadline
        )));
        address approvalDevice = approvalDigest.recover(approvalSignature);
        if (approvalDevice == request.deviceAddress || !accountKeyDirectory.isActiveWithRole(request.emailClaimHash, approvalDevice, ROLE_APPROVAL)) revert InactiveApprovalKey();
        _recordRegistration(request, approvalDevice, AuthorizationMode.AccountApproved);
    }

    function _validateRequest(RegistrationRequest calldata request, uint8 requiredRole) private view {
        if (request.sourceFingerprintCommitment == bytes32(0)) revert EmptyFingerprintCommitment();
        if (request.emailClaimHash == bytes32(0)) revert EmptyEmailClaimHash();
        if (request.deviceAddress == address(0)) revert InvalidDeviceAddress();
        if (request.deadline == 0 || block.timestamp > request.deadline) revert ExpiredRequest();
        if (!accountKeyDirectory.isActiveWithRole(request.emailClaimHash, request.deviceAddress, requiredRole)) {
            if (requiredRole == ROLE_DELEGATED && accountKeyDirectory.isActiveWithRole(request.emailClaimHash, request.deviceAddress, ROLE_PIPELINE)) revert ApprovalRequired();
            revert InactiveDeviceKey();
        }
        uint256 expectedNonce = nonces[request.deviceAddress];
        if (request.nonce != expectedNonce) revert InvalidNonce(expectedNonce, request.nonce);
    }

    function _validatePipelineSignature(RegistrationRequest calldata request, bytes calldata signature) private view {
        bytes32 digest = _hashTypedDataV4(keccak256(abi.encode(REGISTRATION_TYPEHASH, request.sourceFingerprintCommitment, request.emailClaimHash, request.deviceAddress, request.nonce, request.deadline)));
        if (digest.recover(signature) != request.deviceAddress) revert InvalidSignature();
    }

    function _recordRegistration(RegistrationRequest calldata request, address approvalDevice, AuthorizationMode mode) private {
        bytes32 key = registryKey(request.sourceFingerprintCommitment, request.emailClaimHash);
        if (registrations[key].exists) revert AlreadyRegistered();
        nonces[request.deviceAddress] += 1;
        uint32 accountEpoch_ = accountKeyDirectory.accountEpoch(request.emailClaimHash);
        uint64 registeredAt = uint64(block.timestamp);
        registrations[key] = Registration(request.emailClaimHash, request.deviceAddress, approvalDevice, accountEpoch_, registeredAt, mode, true);
        emit DocumentRegistered(key, request.emailClaimHash, request.deviceAddress, approvalDevice, accountEpoch_, registeredAt, mode);
    }

    function registryKey(bytes32 sourceFingerprintCommitment, bytes32 emailClaimHash) public pure returns (bytes32) {
        return keccak256(abi.encode(REGISTRY_KEY_TYPEHASH, sourceFingerprintCommitment, emailClaimHash));
    }

    function getRegistration(bytes32 registryKey_) external view returns (Registration memory) {
        Registration memory registration = registrations[registryKey_];
        if (!registration.exists) revert NotRegistered();
        return registration;
    }

    function isRegistered(bytes32 registryKey_) external view returns (bool) { return registrations[registryKey_].exists; }
    function nextNonce(address deviceAddress) external view returns (uint256) { return nonces[deviceAddress]; }
    function version() external pure returns (string memory) { return VERSION; }

    function setNextRegistry(address nextRegistry_) public onlyOwner {
        if (nextRegistry_ == address(this)) revert InvalidRegistry();
        nextRegistry = nextRegistry_;
        emit NextRegistrySet(nextRegistry_);
    }
    function retire(address nextRegistry_) external onlyOwner {
        if (retired) revert RegistryIsRetired();
        if (nextRegistry_ == address(0)) revert InvalidRegistry();
        setNextRegistry(nextRegistry_);
        retired = true;
        emit RegistryRetired(nextRegistry_);
    }

    function renounceOwnership() public override onlyOwner {
        if (!retired) revert MustRetireBeforeRenouncingOwnership();
        super.renounceOwnership();
    }
}

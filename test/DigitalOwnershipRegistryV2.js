const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");
const vector = require("../test-vectors/account-device-v2.json");

describe("DigitalOwnershipRegistryV2", function () {
  let directory, registry, device, delegatedDevice, bootstrap, relayer, domain, directoryDomain;
  beforeEach(async function () {
    [relayer] = await ethers.getSigners();
    const Directory = await ethers.getContractFactory("AccountKeyDirectoryV2");
    directory = await Directory.deploy(vector.addresses.bootstrapAuthority, vector.lifecycleAddresses.recoveryAuthority, ethers.ZeroAddress, relayer.address);
    await directory.waitForDeployment();
    const Registry = await ethers.getContractFactory("DigitalOwnershipRegistryV2");
    registry = await Registry.deploy(await directory.getAddress(), ethers.ZeroAddress, relayer.address);
    await registry.waitForDeployment();
    device = new ethers.Wallet("0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80");
    bootstrap = new ethers.Wallet("0x59c6995e998f97a5a0044976f0945389dc9e86dae88c7a8412ae2f61a7a8f7e0");
    directoryDomain = { name: "DigitalOwnershipAccountKeyDirectory", version: "2", chainId: 31337, verifyingContract: await directory.getAddress() };
    await directory.enrollInitialKey(vector.initialEnrollment.value, await device.signTypedData(directoryDomain, vector.initialEnrollment.deviceTypes, vector.initialEnrollment.value), await bootstrap.signTypedData(directoryDomain, vector.initialEnrollment.bootstrapTypes, vector.initialEnrollment.value));
    delegatedDevice = new ethers.Wallet(`0x${"33".repeat(32)}`);
    const delegatedAddition = {
      emailClaimHash: vector.emailClaimHash,
      authorizingDevice: device.address,
      newDevice: delegatedDevice.address,
      newDeviceExpiresAt: 0,
      role: 3,
      nonce: "1",
      deadline: vector.registration.value.deadline,
    };
    await directory.addKey(
      delegatedAddition,
      await device.signTypedData(directoryDomain, vector.keyAddition.authorizingTypes, delegatedAddition),
      await delegatedDevice.signTypedData(directoryDomain, vector.keyAddition.newKeyPossessionTypes, delegatedAddition),
    );
    domain = { name: "DigitalOwnershipRegistry", version: "2", chainId: 31337, verifyingContract: await registry.getAddress() };
  });

  async function signedRequest(wallet = delegatedDevice, overrides = {}) {
    const request = { ...vector.registration.value, deviceAddress: wallet.address, nonce: "0", ...overrides };
    return [request, await wallet.signTypedData(domain, vector.registration.types, request)];
  }

  it("restricts both registration paths to the current relayer", async function () {
    const [, replacement] = await ethers.getSigners();
    const [request, signature] = await signedRequest();
    await expect(registry.connect(replacement).registerWithDeviceSignature(request, signature))
      .to.be.revertedWithCustomError(registry, "UnauthorizedRelayer");
    await expect(registry.connect(replacement).registerWithAccountApproval(request, signature, signature))
      .to.be.revertedWithCustomError(registry, "UnauthorizedRelayer");
    await expect(registry.connect(replacement).setRelayer(replacement.address))
      .to.be.revertedWithCustomError(registry, "OwnableUnauthorizedAccount");
    await expect(registry.setRelayer(ethers.ZeroAddress))
      .to.be.revertedWithCustomError(registry, "InvalidRelayer");
    await expect(registry.setRelayer(replacement.address))
      .to.emit(registry, "RelayerUpdated").withArgs(relayer.address, replacement.address);
    expect(await directory.relayer()).to.equal(relayer.address);
    await expect(registry.registerWithDeviceSignature(request, signature))
      .to.be.revertedWithCustomError(registry, "UnauthorizedRelayer");
    await registry.connect(replacement).registerWithDeviceSignature(request, signature);
  });

  it("relays an explicitly delegated registration without making the relayer the registrant", async function () {
    const [request, signature] = await signedRequest();
    await registry.connect(relayer).registerWithDeviceSignature(request, signature);
    const key = await registry.registryKey(request.sourceFingerprintCommitment, request.emailClaimHash);
    const registration = await registry.getRegistration(key);
    expect(registration.deviceAddress).to.equal(delegatedDevice.address);
    expect(registration.emailClaimHash).to.equal(vector.emailClaimHash);
    expect(registration.accountEpoch).to.equal(1);
    expect(registration.authorizationMode).to.equal(1);
    expect(await directory.wasActiveWithRoleAt(vector.emailClaimHash, delegatedDevice.address, registration.accountEpoch, registration.registeredAt, 3)).to.equal(true);
    expect(await registry.nextNonce(delegatedDevice.address)).to.equal(1);
  });

  it("rejects replay and a signer that is not an active account key", async function () {
    const [request, signature] = await signedRequest();
    await registry.registerWithDeviceSignature(request, signature);
    await expect(registry.registerWithDeviceSignature(request, signature)).to.be.revertedWithCustomError(registry, "InvalidNonce");
    const stranger = new ethers.Wallet(`0x${"44".repeat(32)}`);
    const invalidRequest = { ...request, deviceAddress: stranger.address, nonce: "0" };
    const invalidSignature = await stranger.signTypedData(domain, vector.registration.types, invalidRequest);
    await expect(registry.registerWithDeviceSignature(invalidRequest, invalidSignature)).to.be.revertedWithCustomError(registry, "InactiveDeviceKey");
  });

  it("requires a separate approval signature for a pipeline device", async function () {
    const pipeline = new ethers.Wallet(`0x${"22".repeat(32)}`);
    const addition = {
      emailClaimHash: vector.emailClaimHash, authorizingDevice: device.address, newDevice: pipeline.address,
      newDeviceExpiresAt: 0, role: 2, nonce: "2", deadline: vector.registration.value.deadline,
    };
    await directory.addKey(addition,
      await device.signTypedData(directoryDomain, vector.keyAddition.authorizingTypes, addition),
      await pipeline.signTypedData(directoryDomain, vector.keyAddition.newKeyPossessionTypes, addition));
    const [request, pipelineSignature] = await signedRequest(pipeline);
    await expect(registry.registerWithDeviceSignature(request, pipelineSignature)).to.be.revertedWithCustomError(registry, "ApprovalRequired");
    const approvalTypes = { AccountApproval: [
      { name: "sourceFingerprintCommitment", type: "bytes32" }, { name: "emailClaimHash", type: "bytes32" },
      { name: "pipelineDevice", type: "address" }, { name: "pipelineNonce", type: "uint256" }, { name: "deadline", type: "uint64" },
    ] };
    const approvalSignature = await device.signTypedData(domain, approvalTypes, {
      sourceFingerprintCommitment: request.sourceFingerprintCommitment, emailClaimHash: request.emailClaimHash,
      pipelineDevice: request.deviceAddress, pipelineNonce: request.nonce, deadline: request.deadline,
    });
    await registry.registerWithAccountApproval(request, pipelineSignature, approvalSignature);
    const registration = await registry.getRegistration(await registry.registryKey(request.sourceFingerprintCommitment, request.emailClaimHash));
    expect(registration.deviceAddress).to.equal(pipeline.address);
    expect(registration.approvalDeviceAddress).to.equal(device.address);
    expect(registration.authorizationMode).to.equal(2);
  });

  it("rejects altered content, expired requests, a wrong-domain signature, and duplicate evidence", async function () {
    const [request, signature] = await signedRequest();
    const changedRequest = { ...request, sourceFingerprintCommitment: ethers.keccak256(ethers.toUtf8Bytes("changed")) };
    await expect(registry.registerWithDeviceSignature(changedRequest, signature)).to.be.revertedWithCustomError(registry, "InvalidSignature");
    const [expiredRequest, expiredSignature] = await signedRequest(undefined, { deadline: 1 });
    await expect(registry.registerWithDeviceSignature(expiredRequest, expiredSignature)).to.be.revertedWithCustomError(registry, "ExpiredRequest");

    const wrongDomain = { ...domain, chainId: 42161 };
    const wrongDomainSignature = await delegatedDevice.signTypedData(wrongDomain, vector.registration.types, request);
    await expect(registry.registerWithDeviceSignature(request, wrongDomainSignature)).to.be.revertedWithCustomError(registry, "InvalidSignature");

    await registry.registerWithDeviceSignature(request, signature);
    const [duplicateRequest, duplicateSignature] = await signedRequest(undefined, { nonce: "1" });
    await expect(registry.registerWithDeviceSignature(duplicateRequest, duplicateSignature)).to.be.revertedWithCustomError(registry, "AlreadyRegistered");
  });

  it("rejects writes after the owner retires the registry", async function () {
    await expect(registry.renounceOwnership()).to.be.revertedWithCustomError(registry, "MustRetireBeforeRenouncingOwnership");
    await registry.retire("0x0000000000000000000000000000000000000001");
    const [request, signature] = await signedRequest();
    await expect(registry.registerWithDeviceSignature(request, signature)).to.be.revertedWithCustomError(registry, "RegistryIsRetired");
    await registry.renounceOwnership();
    expect(await registry.owner()).to.equal(ethers.ZeroAddress);
  });

  it("preserves historical verification after the Directory and Registry retire", async function () {
    const [request, signature] = await signedRequest();
    await registry.registerWithDeviceSignature(request, signature);
    const key = await registry.registryKey(request.sourceFingerprintCommitment, request.emailClaimHash);
    const before = await registry.getRegistration(key);
    const [, successor] = await ethers.getSigners();
    await directory.retire(successor.address);
    await registry.retire(successor.address);
    expect(await directory.isActive(request.emailClaimHash, request.deviceAddress)).to.equal(false);
    expect(await registry.getRegistration(key)).to.deep.equal(before);
    expect(await directory.wasActiveWithRoleAt(
      request.emailClaimHash, request.deviceAddress, before.accountEpoch, before.registeredAt, 3,
    )).to.equal(true);
  });

  it("rejects a malformed signature before registration state changes", async function () {
    const [request] = await signedRequest();
    await expect(registry.registerWithDeviceSignature(request, "0x1234"))
      .to.be.revertedWithCustomError(registry, "ECDSAInvalidSignatureLength");
    expect(await registry.nextNonce(delegatedDevice.address)).to.equal(0);
  });

  it("rejects a device key at the exact second of its directory expiry", async function () {
    const expiresAt = BigInt((await time.latest()) + 60);
    const secondDevice = new ethers.Wallet(`0x${"22".repeat(32)}`);
    const addition = {
      emailClaimHash: vector.emailClaimHash,
      authorizingDevice: device.address,
      newDevice: secondDevice.address,
      newDeviceExpiresAt: expiresAt,
      role: 3,
      nonce: "2",
      deadline: vector.registration.value.deadline,
    };
    await directory.addKey(
      addition,
      await device.signTypedData(directoryDomain, vector.keyAddition.authorizingTypes, addition),
      await secondDevice.signTypedData(directoryDomain, vector.keyAddition.newKeyPossessionTypes, addition),
    );
    await time.setNextBlockTimestamp(expiresAt);
    const request = { ...vector.registration.value, deviceAddress: secondDevice.address, nonce: "0" };
    const signature = await secondDevice.signTypedData(domain, vector.registration.types, request);
    await expect(registry.registerWithDeviceSignature(request, signature)).to.be.revertedWithCustomError(registry, "InactiveDeviceKey");
  });
});

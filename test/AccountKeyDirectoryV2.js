const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");
const vector = require("../test-vectors/account-device-v2.json");

describe("AccountKeyDirectoryV2", function () {
  let directory;
  let relayer;
  let device;
  let bootstrap;
  let newDevice;
  let recoveredDevice;
  let recoveryAuthority;
  let domain;

  beforeEach(async function () {
    [relayer] = await ethers.getSigners();
    const Directory = await ethers.getContractFactory("AccountKeyDirectoryV2");
    directory = await Directory.deploy(
      vector.addresses.bootstrapAuthority,
      vector.lifecycleAddresses.recoveryAuthority,
      ethers.ZeroAddress,
      relayer.address,
    );
    await directory.waitForDeployment();
    device = new ethers.Wallet("0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80");
    bootstrap = new ethers.Wallet("0x59c6995e998f97a5a0044976f0945389dc9e86dae88c7a8412ae2f61a7a8f7e0");
    newDevice = new ethers.Wallet(`0x${"22".repeat(32)}`);
    recoveredDevice = new ethers.Wallet(`0x${"33".repeat(32)}`);
    recoveryAuthority = new ethers.Wallet(`0x${"55".repeat(32)}`);
    domain = {
      name: "DigitalOwnershipAccountKeyDirectory",
      version: "2",
      chainId: 31337,
      verifyingContract: await directory.getAddress(),
    };
  });

  async function signatures() {
    const enrollment = vector.initialEnrollment.value;
    const addition = vector.keyAddition.value;
    const revocation = vector.keyRevocation.value;
    const recovery = vector.accountRecovery.value;
    return {
      enrollment,
      enrollmentDevice: await device.signTypedData(domain, vector.initialEnrollment.deviceTypes, enrollment),
      enrollmentBootstrap: await bootstrap.signTypedData(domain, vector.initialEnrollment.bootstrapTypes, enrollment),
      addition,
      additionAuthorizer: await device.signTypedData(domain, vector.keyAddition.authorizingTypes, addition),
      additionPossession: await newDevice.signTypedData(domain, vector.keyAddition.newKeyPossessionTypes, addition),
      revocation,
      revocationAuthorizer: await newDevice.signTypedData(domain, vector.keyRevocation.types, revocation),
      recovery,
      recoveryPossession: await recoveredDevice.signTypedData(domain, vector.accountRecovery.newKeyPossessionTypes, recovery),
      recoveryAuthority: await recoveryAuthority.signTypedData(domain, vector.accountRecovery.recoveryAuthorityTypes, recovery),
    };
  }

  it("requires the current relayer for all four lifecycle actions", async function () {
    const [, replacement] = await ethers.getSigners();
    const signed = await signatures();
    const unauthorised = directory.connect(replacement);
    await expect(unauthorised.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap))
      .to.be.revertedWithCustomError(directory, "UnauthorizedRelayer");
    await expect(unauthorised.addKey(signed.addition, signed.additionAuthorizer, signed.additionPossession))
      .to.be.revertedWithCustomError(directory, "UnauthorizedRelayer");
    await expect(unauthorised.revokeKey(signed.revocation, signed.revocationAuthorizer))
      .to.be.revertedWithCustomError(directory, "UnauthorizedRelayer");
    await expect(unauthorised.recoverAccount(signed.recovery, signed.recoveryPossession, signed.recoveryAuthority))
      .to.be.revertedWithCustomError(directory, "UnauthorizedRelayer");
    await expect(unauthorised.setRelayer(replacement.address)).to.be.revertedWithCustomError(directory, "OwnableUnauthorizedAccount");
    await expect(directory.setRelayer(ethers.ZeroAddress)).to.be.revertedWithCustomError(directory, "InvalidRelayer");
    await expect(directory.setRelayer(replacement.address)).to.emit(directory, "RelayerUpdated")
      .withArgs(relayer.address, replacement.address);
    await expect(directory.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap))
      .to.be.revertedWithCustomError(directory, "UnauthorizedRelayer");
    await unauthorised.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap);
  });

  it("records an initial key, replacement, revocation, and recovery history", async function () {
    const signed = await signatures();
    const enrollment = signed.enrollment;
    await directory.enrollInitialKey(
      enrollment,
      signed.enrollmentDevice,
      signed.enrollmentBootstrap,
    );
    expect(await directory.isActive(vector.emailClaimHash, vector.addresses.device)).to.equal(true);
    expect(await directory.isActiveWithRole(vector.emailClaimHash, vector.addresses.device, 1)).to.equal(true);
    expect(await directory.nextNonce(vector.emailClaimHash)).to.equal(1);

    await directory.addKey(
      signed.addition,
      signed.additionAuthorizer,
      signed.additionPossession,
    );
    expect(await directory.isActive(vector.emailClaimHash, vector.lifecycleAddresses.newDevice)).to.equal(true);
    expect(await directory.isActiveWithRole(vector.emailClaimHash, vector.lifecycleAddresses.newDevice, 1)).to.equal(true);
    expect(await directory.nextNonce(vector.emailClaimHash)).to.equal(2);

    const newDeviceHistoricTime = await time.latest();

    await directory.revokeKey(signed.revocation, signed.revocationAuthorizer);
    expect(await directory.isActive(vector.emailClaimHash, vector.addresses.device)).to.equal(false);
    expect(await directory.isActive(vector.emailClaimHash, vector.lifecycleAddresses.newDevice)).to.equal(true);
    expect(await directory.nextNonce(vector.emailClaimHash)).to.equal(3);

    await directory.recoverAccount(
      signed.recovery,
      signed.recoveryPossession,
      signed.recoveryAuthority,
    );
    expect(await directory.accountEpoch(vector.emailClaimHash)).to.equal(2);
    expect(await directory.isActive(vector.emailClaimHash, vector.lifecycleAddresses.newDevice)).to.equal(false);
    expect(await directory.isActive(vector.emailClaimHash, vector.lifecycleAddresses.recoveredDevice)).to.equal(true);
    expect(await directory.nextNonce(vector.emailClaimHash)).to.equal(4);
    expect(await directory.wasActiveAt(vector.emailClaimHash, vector.lifecycleAddresses.newDevice, 1, newDeviceHistoricTime)).to.equal(true);
    expect(await directory.wasActiveAt(vector.emailClaimHash, vector.lifecycleAddresses.newDevice, 1, await time.latest())).to.equal(true);
    await time.increase(1);
    expect(await directory.wasActiveAt(vector.emailClaimHash, vector.lifecycleAddresses.newDevice, 1, await time.latest())).to.equal(false);

    const secondReplacement = ethers.Wallet.createRandom();
    const secondRecovery = {
      ...signed.recovery,
      newDevice: secondReplacement.address,
      nonce: await directory.nextNonce(vector.emailClaimHash),
    };
    await directory.recoverAccount(
      secondRecovery,
      await secondReplacement.signTypedData(domain, vector.accountRecovery.newKeyPossessionTypes, secondRecovery),
      await recoveryAuthority.signTypedData(domain, vector.accountRecovery.recoveryAuthorityTypes, secondRecovery),
    );
    expect(await directory.accountEpoch(vector.emailClaimHash)).to.equal(3);
    expect(await directory.nextNonce(vector.emailClaimHash)).to.equal(5);
    expect(await directory.isActive(vector.emailClaimHash, recoveredDevice.address)).to.equal(false);
    expect(await directory.isActiveWithRole(vector.emailClaimHash, secondReplacement.address, 1)).to.equal(true);
  });

  it("rejects a replayed lifecycle request", async function () {
    const signed = await signatures();
    await directory.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap);
    await expect(
      directory.enrollInitialKey(
        signed.enrollment,
        signed.enrollmentDevice,
        signed.enrollmentBootstrap,
      ),
    ).to.be.revertedWithCustomError(directory, "AccountAlreadyInitialized");
  });

  it("becomes read-only and inactive only after retirement", async function () {
    const signed = await signatures();
    await directory.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap);
    await expect(directory.renounceOwnership()).to.be.revertedWithCustomError(directory, "MustRetireBeforeRenouncingOwnership");
    await directory.retire("0x0000000000000000000000000000000000000001");
    expect(await directory.isActive(vector.emailClaimHash, vector.addresses.device)).to.equal(false);
    await expect(directory.addKey(signed.addition, signed.additionAuthorizer, signed.additionPossession)).to.be.revertedWithCustomError(directory, "DirectoryIsRetired");
    await directory.renounceOwnership();
    expect(await directory.owner()).to.equal(ethers.ZeroAddress);
  });

  it("requires an approval device to add another key", async function () {
    const signed = await signatures();
    await directory.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap);
    const pipeline = new ethers.Wallet(`0x${"66".repeat(32)}`);
    const pipelineAddition = { ...signed.addition, newDevice: pipeline.address, role: 2, nonce: "1" };
    await directory.addKey(
      pipelineAddition,
      await device.signTypedData(domain, vector.keyAddition.authorizingTypes, pipelineAddition),
      await pipeline.signTypedData(domain, vector.keyAddition.newKeyPossessionTypes, pipelineAddition),
    );
    const attemptedAddition = { ...pipelineAddition, authorizingDevice: pipeline.address, newDevice: newDevice.address, role: 3, nonce: "2" };
    await expect(directory.addKey(
      attemptedAddition,
      await pipeline.signTypedData(domain, vector.keyAddition.authorizingTypes, attemptedAddition),
      await newDevice.signTypedData(domain, vector.keyAddition.newKeyPossessionTypes, attemptedAddition),
    )).to.be.revertedWithCustomError(directory, "InactiveApprovalKey");
  });

  it("lets the owner rotate authorities only until they are permanently locked", async function () {
    const [, nonOwner] = await ethers.getSigners();
    const nextBootstrap = ethers.Wallet.createRandom();
    const nextRecovery = ethers.Wallet.createRandom();

    await expect(directory.connect(nonOwner).setBootstrapAuthority(nextBootstrap.address))
      .to.be.revertedWithCustomError(directory, "OwnableUnauthorizedAccount");

    await expect(directory.setBootstrapAuthority(nextBootstrap.address))
      .to.emit(directory, "BootstrapAuthoritySet")
      .withArgs(vector.addresses.bootstrapAuthority, nextBootstrap.address);
    expect(await directory.bootstrapAuthority()).to.equal(nextBootstrap.address);

    await expect(directory.setRecoveryAuthority(nextRecovery.address))
      .to.emit(directory, "RecoveryAuthoritySet")
      .withArgs(vector.lifecycleAddresses.recoveryAuthority, nextRecovery.address);
    expect(await directory.recoveryAuthority()).to.equal(nextRecovery.address);

    await expect(directory.lockAuthorities())
      .to.emit(directory, "AuthoritiesLocked").withArgs(relayer.address);
    expect(await directory.authoritiesLocked()).to.equal(true);
    await expect(directory.setBootstrapAuthority(ethers.Wallet.createRandom().address))
      .to.be.revertedWithCustomError(directory, "AuthorityUpdatesLocked");
    await expect(directory.setRecoveryAuthority(ethers.Wallet.createRandom().address))
      .to.be.revertedWithCustomError(directory, "AuthorityUpdatesLocked");
  });

  it("never permits an authority address to be reused as a device key", async function () {
    const signed = await signatures();
    await directory.enrollInitialKey(signed.enrollment, signed.enrollmentDevice, signed.enrollmentBootstrap);
    const formerBootstrap = vector.addresses.bootstrapAuthority;
    const nextBootstrap = ethers.Wallet.createRandom();
    await directory.setBootstrapAuthority(nextBootstrap.address);

    const reservedAuthorityAddition = {
      ...signed.addition,
      newDevice: formerBootstrap,
      role: 2,
      nonce: "1",
    };
    await expect(directory.addKey(
      reservedAuthorityAddition,
      await device.signTypedData(domain, vector.keyAddition.authorizingTypes, reservedAuthorityAddition),
      await bootstrap.signTypedData(domain, vector.keyAddition.newKeyPossessionTypes, reservedAuthorityAddition),
    )).to.be.revertedWithCustomError(directory, "InvalidDeviceAddress");
  });
});

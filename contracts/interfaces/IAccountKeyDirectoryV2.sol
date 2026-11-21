// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IAccountKeyDirectoryV2 {
    function isActive(bytes32 emailClaimHash, address deviceAddress) external view returns (bool);
    function isActiveWithRole(bytes32 emailClaimHash, address deviceAddress, uint8 expectedRole) external view returns (bool);
    function accountEpoch(bytes32 emailClaimHash) external view returns (uint32);
    function wasActiveAt(bytes32 emailClaimHash, address deviceAddress, uint32 accountEpoch_, uint64 timestamp) external view returns (bool);
    function wasActiveWithRoleAt(bytes32 emailClaimHash, address deviceAddress, uint32 accountEpoch_, uint64 timestamp, uint8 expectedRole) external view returns (bool);
}

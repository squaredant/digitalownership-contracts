# Pilot candidate build

Compiler Solidity `0.8.20+commit.a1b79de6`, optimizer enabled with 200
runs, EVM target `paris`, and OpenZeppelin Contracts `5.0.0`.

| Contract | Creation bytecode SHA-256 | Runtime template SHA-256 |
| --- | --- | --- |
| AccountKeyDirectoryV2 | `d9be3ecd4f3776d5fe27919e5961fa84cd35bc821db5e9331cb6d29274869bdb` | `2dbf4091e001b10a37018f370beee0d782eb93afd350a8ea4602d0d6cbb9bd4e` |
| DigitalOwnershipRegistryV2 | `6204a0de758e333b26d414ca9335908b8e15cefd72fcb5b2ec50027043cd64d0` | `ab78813eb3659826e8e101251d3a88801e949e740eaf19c0fcf6b63eb9426f55` |

The hashes cover raw bytecode bytes. Creation bytecode excludes constructor
arguments. The runtime template precedes substitution of deployment-specific
immutable values.

The candidate matches the reviewed build used for the verified Sepolia
[Directory](https://sepolia.arbiscan.io/address/0x9f63171aab0c19a481014e68249e2377f9cab08c#code)
and [Registry](https://sepolia.arbiscan.io/address/0x851873a424f98d2db3ba0a1e560d7d74a290cd1c#code).
Production deployment addresses are pending.

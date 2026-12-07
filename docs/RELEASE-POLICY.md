# Contract release policy

This repository is the canonical public source for the DigitalOwnership V2
contract protocol. A release tag is an audit reference, not a deployment by
itself.

For every published contract release:

1. run `npm ci`, `npm run compile`, and `npm test` from a clean checkout;
2. include generated ABI JSON for each public contract under
   `abi/`;
3. for a deployed release, publish a versioned network manifest with the
   exact deployment transaction hash, block number, addresses, predecessors,
   and source-release tag;
4. for a deployed release, verify the source on the network explorer and link it from the
   release notes;
5. tag the commit, for example `v2.0.0`; and
6. configure applications to refer to that immutable tag and the manifest,
   never to `main`.

Do not rewrite, delete, or silently replace a deployment manifest for a
released network. Publish a successor deployment and a new tag instead.

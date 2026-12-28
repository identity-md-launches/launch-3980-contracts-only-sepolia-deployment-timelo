# Launch handoff

Deploy exactly one application: `TimeLockMerkleDropH08` from
`src/TimeLockMerkleDropH08.sol`, on Sepolia (`11155111`). Constructor arguments are
the empty list, constructor encoding is empty bytes, and creation transaction
value is zero. There are no library link addresses, dependent contracts, tokens,
pools, proxies, initialization calls, or deploy-time clock restrictions.

The owner is permanently `0x293a101C65A367263141E0F354f1c6fCD190CEf3`, the supplied
launch owner. Deployment through a factory does not change it. This value is not
an inferred deployer address. No private key or funded wallet was accessed.

## Reproducible artifact

Build with Solidity `0.8.24+commit.e11b9ed9`, Shanghai, optimizer enabled with 200
runs, and `bytecode_hash = "none"`, as specified by `foundry.toml`. Source dependencies
are pinned to OpenZeppelin Contracts v5.0.2 and forge-std v1.9.7. All used library
functions are internal and compiled into the application.

After `forge build`, run `python3 scripts/export_release.py`. The output is
`deployment/TimeLockMerkleDropH08.json`. It includes creation bytecode, runtime,
ABI, selectors, compiler settings and SHA-256 hashes of compilation sources.
The exporter rejects the wrong compiler, metadata-hash setting, library links,
runtime patching requirements, or nonempty/payable constructors. Rebuild and
regenerate the handoff whenever production source or compiler settings change.

This JSON is a build artifact, not the network launch manifest. The authorized
manifest and deployment stages remain responsible for their own approvals and
transactions. No worker transaction or alternative direct-deployment script is
needed. Use the existing launch service to supply confirmed deployment identifiers.

## Before launch

1. Complete independent review of the final source and launch manifest. This
   repository's tests and self-review are not an independent security audit.
2. Review the documented eligibility limitation: empty proofs are rejected by
   `claim()` (confirm the tree has more than one leaf), but inner-node "leaves" and
   unbound indices/callers are still accepted. A restricted eight-seat campaign cannot
   rely on this API alone. Changing that policy requires changing the requested
   design before deployment.
3. Confirm the fixed owner can operate the supplied wallet. There is no ownership
   transfer, recovery administrator, pause, or extension of the claim window.
4. Verify the campaign's actual leaf schema, participant data and proofs against
   the fixed root. Those inputs were absent; no claim about their correctness is made.
5. Schedule inclusion before `1798678800` if the entire window should be available.
   Deployment later is valid, including after expiry, but does not reopen claims.

## After launch

1. Obtain the actual contract address and transaction receipt from the authorized
   launch handoff. No address or receipt exists in this build submission; both
   fields in the build artifact are intentionally `null`.
2. Check chain ID `11155111`, successful receipt, and deployed runtime against the
   exported `runtimeBytecode`. Verify source using the exact compiler/settings.
3. Read `owner()`, `DROP_HOUR()`, `UNLOCK_AT()`, `EXPIRES_AT()`, `MERKLE_ROOT()`,
   `symbol()` and `totalSupply()` and compare to the README table.
4. Publish the confirmed address and intended campaign materials. Subscribe to
   `DropClaimed` by its indexed hour/index/caller; handle reorgs and finality. A
   claim event establishes only the recorded action, not authorized eligibility.
5. At or after `1798765200`, the fixed owner may submit
   `sweepAfterExpiry(address payable to)` from that wallet to a reviewed recipient
   that accepts ETH. This is the only owner operation. Select an actual recipient
   at transaction time; none is invented in this repository. Failed recipients
   leave funds intact and can be replaced in a later owner transaction.

There are no owner-settable configuration values after launch. Do not send tokens,
expect an automatic sweep, or treat optional ETH as a prize pool. Native ETH may be
swept after expiry even if deposited late or forced into the contract. Losing the
owner key leaves it locked permanently. The fixed timestamps cannot be extended.

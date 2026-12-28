# TimeLockMerkleDropH08

Contracts-only implementation of Secret Santa (#simsanta), Hour 08 for cee.wtf:
**“Full House: Eight Seats, Eight Bars, 208 MIDI Notes.”** This repository implements the
specified non-token claim vault. It neither generates nor stores music. Claims record
an index, opaque leaf, caller, and timestamp; they do not transfer an asset.

The contract has zero constructor arguments, no protocol token, zero protocol fees,
no pause or upgrade mechanism, and one fixed owner power: sweeping optional native
ETH after expiry. Network gas is still paid by transaction senders.

## Fixed deployment parameters

| Parameter | Value |
| --- | --- |
| Solidity contract | `src/TimeLockMerkleDropH08.sol:TimeLockMerkleDropH08` |
| Target chain | Sepolia, chain ID `11155111` |
| Constructor arguments / deployment ETH | None / `0` wei |
| Compiler | Solidity `0.8.24`, pinned in `foundry.toml` |
| EVM / optimizer / metadata hash | Shanghai / enabled, 200 runs / `none` |
| `symbol()` / `totalSupply()` | `TLMD08` / `0` |
| `DROP_HOUR` | `8` |
| `UNLOCK_AT` | `1798678800` = `2026-12-31T01:00:00Z` |
| `EXPIRES_AT` | `1798765200` = `2027-01-01T01:00:00Z` |
| Window | Exactly `86400` seconds; unlock inclusive, expiry exclusive |
| `MERKLE_ROOT` | `0xe1796a0d78a1800f14c2650328d2be5360a8870568778713b231db3f0b2aab44` |
| Fixed `owner()` | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |

The owner is the address supplied in the task's launch parameters. It is compiled
into the contract to satisfy both the zero-argument constructor and factory-safe
ownership requirements. Neither the deploying factory nor `tx.origin` gains any
authority. Ownership cannot be transferred or renounced. The constructor performs
no external calls, reads no clock, and succeeds before, during, and after the window.
Deployment after expiry succeeds but leaves claims permanently closed.

## Claim semantics and limitations

**This exact API does not enforce eight eligible recipients or exclusive participant
claims.** It checks `MerkleProof.verify(proof, MERKLE_ROOT, leaf)` on a caller-supplied
opaque leaf. It does not derive that leaf from the caller or index, does not limit
indices to eight seats, and does not prevent the same leaf being used at other
indices. Claims can be copied or front-run. The first successful caller for an index
is recorded permanently.

OpenZeppelin's verifier accepts `leaf == MERKLE_ROOT` with an empty proof, and the
root is public. `claim()` therefore rejects every zero-length proof with
`InvalidProof` (same error, same precedence: after the time and duplicate checks).
`verifyLeaf()` remains exactly `MerkleProof.verify` as specified, so
`verifyLeaf(MERKLE_ROOT, [])` still returns true; only `claim()` adds the rule.

**Requester assumption:** the tree behind `MERKLE_ROOT` has more than one leaf. A
single-leaf tree (leaf == root) would be unclaimable with this rule.

**Remaining known limitations (need the requester's leaf schema to close):**
- Leaves and inner nodes are not domain-separated and no proof depth is enforced, so
  once any genuine proof is public, an inner node with a shortened (non-empty) proof
  also verifies.
- A valid `(leaf, proof)` is a bearer credential: it is not bound to `index` or
  `msg.sender` and is not consumed, so it can be front-run or replayed at other
  indices. Binding it (e.g. requiring
  `leaf == keccak256(bytes.concat(keccak256(abi.encode(index, msg.sender))))`) is only
  correct if the dataset was built with that schema, which was not supplied.

Do not treat claim events as evidence of exclusive eligibility, identity, ownership
of music, or entitlement to funds.

The actual participant dataset and leaf encoding were not provided. Success tests
run the project's exact runtime bytecode with only the 32-byte root constant
replaced (`vm.etch`) by the root of a known 8-leaf sorted-pair test tree, and claim
with genuine 3-element proofs. No production participant data or proofs have been
invented. See [the security review](docs/SECURITY.md) for the concrete implications.

## API and funds

`claim(index, leaf, proof)` is nonpayable and checks, in this exact order:

1. Before unlock: `NotYetUnlocked()`.
2. At or after expiry: `DropExpired()`.
3. Already claimed index: `AlreadyClaimed()`.
4. Failed Merkle verification: `InvalidProof()`.

Success sets one bit in a 256-indices-per-word bitmap, stores the record, and emits
`DropClaimed(uint8 indexed dropHour, uint256 indexed index, address indexed claimant,
bytes32 leaf, uint64 claimedAt)`. The fixed window makes the timestamp cast to
`uint64` safe. There are no external calls or payments in `claim`.

| View | Result |
| --- | --- |
| `isWindowOpen()` | `block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT` |
| `isClaimed(index)` | Whether that index's bitmap bit is set |
| `claimRecord(index)` | `(address claimant, bytes32 leaf, uint64 claimedAt)`; all zero for an untouched index |
| `verifyLeaf(leaf, proof)` | OpenZeppelin sorted-pair Merkle verification, regardless of time or prior claims |
| Constant getters, `owner()`, `symbol()`, `totalSupply()` | Fixed values shown above |

Empty-calldata native ETH transfers are accepted at any time. They grant no rights,
are not required for claiming, and cannot be refunded by a depositor. There is no
ERC-20 or NFT rescue path; do not send tokens to this contract.

`sweepAfterExpiry(address payable to)` is nonpayable, protected by OpenZeppelin's
`ReentrancyGuard`, and owner-only. It reverts with `NotYetExpired()` before expiry,
and otherwise sends the entire native ETH balance to the chosen recipient.
Unauthorized calls revert with `Unauthorized()`. Zero and self recipients revert
with `InvalidRecipient()`; a failing receiver causes `SweepFailed()` and an atomic
rollback. The owner can retry with a different recipient. Zero-balance sweeps emit
`SweptAfterExpiry(to, 0)` without a receiver call. Later deposits can be swept again.
There is no fee or claim payout withheld from a sweep.

## Build and test

All Solidity dependencies are vendored as ordinary source files. No submodules,
package download, RPC, environment configuration, FFI, or filesystem cheatcode
permissions are required by the tests. Foundry and the pinned Solidity compiler
are toolchain prerequisites; no compiler binary is shipped.

```sh
python3 scripts/check_dependencies.py
forge build
forge test
forge fmt --check
python3 scripts/export_release.py
```

`foundry.toml` pins 1,024 cases per fuzz test and the assignment's seed:
`0xee3ffeb4f92b04dc86302c4f7644401f1d84839a5680baeeb98cd9ed27581926`.
Each test creates its own contract and fixtures. Tests use no fork, wall-clock
waiting, environment reads or mutations, or reliance on execution order.

The suite covers both exact boundaries, error precedence, persistent records and
event fields, invalid proofs, duplicate claims, bitmap word edges and maximum
indices, optional ETH, owner gating, failed recipients, authorized reentrancy,
repeated sweeps, balance conservation, and factory deployment at arbitrary times.
The local floor rehearsal checks size limits and forbidden runtime opcodes.

The primary task's Solidity 0.8.24 requirement takes precedence over the background
reference's generic 0.8.26 default. Source pragmas are `^0.8.24`; the production
build and exported bytecode use exactly 0.8.24. The supplied launch harness is a
separate bytecode-based verification step. Local results and the compiler-cache
workaround used during this assignment are recorded in [VALIDATION.md](docs/VALIDATION.md).

## Deployment and operations

The [compiled handoff](deployment/TimeLockMerkleDropH08.json) contains the ABI,
creation and runtime bytecode with no library link placeholders, compiler settings, source
hashes, and fixed parameters. It is not `launch.json`. The separate launch stage
writes that manifest and deploys this one application through its authorized factory.

This assignment does not sign, broadcast, or deploy. The handoff's deployed address
and transaction hash are `null` until the launch service supplies confirmed values.
There is no missing owner address, deployer credential, initializer, or post-launch
configuration needed to build this contract. The missing claim dataset remains
explicitly `null`; it is not needed to reproduce the compiled contract.

The owner/operator must review the claim semantics, supply and validate the actual
dataset if the campaign uses one, monitor the fixed window, and retain access to
the fixed owner wallet for any later ETH sweep. A lost owner wallet leaves optional
ETH unrecoverable. The launch service must independently review the source, deploy
on Sepolia with zero ETH, verify the runtime and explorer source, and publish the
confirmed address. See [DEPLOYMENT.md](docs/DEPLOYMENT.md) for the handoff procedure.
No deployment result, address, transaction, dataset, or test result was fabricated.

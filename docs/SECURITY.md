# Scope and review

This is a local implementation review using the task's pinned eth-security
reference, code inspection and adversarial Foundry tests. It is not an independent
audit. Slither and Mythril were not run. The separate launch review remains open.

## Specified eligibility limitation

The contract accepts opaque leaves without deriving them from either `index` or
`msg.sender`. This intentionally preserves the specified API, but the result is
not a restricted eight-person distribution. A valid proof can be submitted by any
caller and reused at other indices; transaction ordering decides who records a
given index. There is no seat-count cap or per-leaf consumption record.

`MerkleProof.verify([], MERKLE_ROOT, MERKLE_ROOT)` returns true under the required
OpenZeppelin implementation, because an empty proof performs no hashing step. Since
the root is public, `claim()` rejects every zero-length proof with `InvalidProof`
(fixed in revision 2; `verifyLeaf()` is unchanged and still mirrors `verify`). This
assumes the production tree has more than one leaf. The inner-node variant (an inner
node submitted as a leaf with a shortened, non-empty proof) remains open until the
requester supplies a leaf schema that allows on-chain leaf derivation or a fixed depth.

No proof schema or actual participant dataset was supplied. There is no evidence
that the root represents eight seats, any specific identity, or any media content.
The stored record must not be used by another system as proof of exclusive eligibility.
Binding an index/caller and enforcing leaf-level constraints would need a changed
specification; it has not been silently added here.

## Custody and authority

Only the supplied fixed owner can sweep ETH, and only at/after expiry. No function
changes this owner, the root, dates, fees, or claim state. The factory and origin
have no privilege. The owner chooses the entire ETH sweep's recipient; there are
no depositor refunds or claimant entitlements. This is an explicit trust assumption.

The claim function performs no external calls. Its effects are atomic and occur
only after all checks. The sweep uses the storage-based OpenZeppelin guard, checks
the recipient and time, snapshots the entire current balance, calls the receiver,
and checks success. The guard blocks an authorized owner callback as well as
unauthorized access. A refusing recipient cannot prevent a later sweep to a different
one. Recipient callbacks may donate new ETH; later balances remain sweepable.

Zero/self recipients are rejected to prevent burning funds or a misleading self
sweep. Empty balances produce a no-op event and do not call the receiver. Repeated
sweeps support later donations. ERC-20/ERC-721 assets are outside scope and have no
recovery function. Optional native ETH is stranded if the owner loses access.

## Arithmetic, clock and deployment

The bitmap uses word `index >> 8` and bit `index & 255`; all uint256 indices are
supported, including the maximum. Bits are ORed, so other claims are preserved.
The record packs its address and uint64 timestamp together; the leaf occupies a
second slot. Public return order remains claimant, leaf, claimedAt.

Claim timestamps are bounded by `1798678800 <= block.timestamp < 1798765200`, well
inside uint64. Boundary tests and fuzzing exercise this half-open interval. Time
is the chain's timestamp, with its normal consensus/block-inclusion uncertainty,
not an off-chain clock. No randomness is derived from it.

Construction initializes the reentrancy guard only. It never consults time, calls
another contract, creates a child application, or assumes code at the owner address.
There is no proxy, upgrade, delegatecall, callcode or selfdestruct path. Libraries
are internal; runtime requires no linked addresses.

## Automated diagnostics

Foundry's linter reports timestamp comparisons, the explicit uint64 conversion,
and reentrancy/event heuristics. The timestamp comparisons are the requested
mechanism, and the conversion is bounded by the fixed expiry. Claim has no external
call; the sweep's only call is guarded and its failure is checked. Events emitted
after a successful sweep are inside that guard; failed sweeps emit none. These
diagnostics are documented rather than hidden with source suppressions.

Vendored source provenance and hashes are in `dependencies.lock.json`. The
OpenZeppelin sources are [MerkleProof v5.0.2](https://github.com/OpenZeppelin/openzeppelin-contracts/blob/v5.0.2/contracts/utils/cryptography/MerkleProof.sol)
and [ReentrancyGuard v5.0.2](https://github.com/OpenZeppelin/openzeppelin-contracts/blob/v5.0.2/contracts/utils/ReentrancyGuard.sol).
Third-party licenses are preserved alongside their source.

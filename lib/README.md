# Vendored dependencies

All dependencies are ordinary files; there are no submodules or install hooks.
Only production-used OpenZeppelin sources and the forge-std Solidity source set
needed for offline tests are included. Files are upstream content; 20 of them (including `MerkleProof.sol`) were re-wrapped by
`forge fmt` (whitespace/line breaks only). `dependencies.lock.json` pins the committed
bytes; `foundry.toml` now excludes `lib/` from formatting so they stay fixed.

| Package | Version | Included subset | License |
| --- | --- | --- | --- |
| [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts/tree/v5.0.2) | v5.0.2 | `MerkleProof.sol`, `ReentrancyGuard.sol` | MIT, `openzeppelin-contracts/LICENSE` |
| [forge-std](https://github.com/foundry-rs/forge-std/tree/v1.9.7) | v1.9.7 | Solidity files under upstream `src/` | Apache-2.0 OR MIT, both license files included |

`dependencies.lock.json` records upstream archive URLs, archive SHA-256 values,
and the SHA-256 of every vendored file. Run `python3 scripts/check_dependencies.py`
to verify those files offline. Archives and compiler binaries are not deliverables.
The compiler only includes internal library code used by the production contract;
forge-std is a test dependency, never an on-chain dependency.

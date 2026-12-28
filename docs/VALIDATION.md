# Local validation

Validation completed against the delivered source with Solidity
`0.8.24+commit.e11b9ed9`, the compiler version pinned in `foundry.toml`.

| Check | Result |
| --- | --- |
| `forge build` | Passed |
| `forge test` | 46 passed, 0 failed, 0 skipped |
| `forge fmt --check` | Passed |
| `python3 scripts/check_dependencies.py` | 33 dependency files verified (20 differ from upstream only by `forge fmt` re-wrapping) |
| `python3 scripts/export_release.py` | ABI/bytecode handoff exported and decoded successfully |
| Creation / runtime size | 2,367 / 2,334 bytes; below 49,152 / 24,576 limits |
| External library links / runtime immutable patches | None |

The test invocation explicitly supplied
`FOUNDRY_FUZZ_SEED=0xee3ffeb4f92b04dc86302c4f7644401f1d84839a5680baeeb98cd9ed27581926`.
That same seed is pinned in the configuration. The 12 fuzz tests each ran 1,024
cases: 12,288 fuzz cases plus 34 unit tests. Suites ran in Foundry's normal parallel
execution with isolated fixtures and no network or environment-dependent tests.

## Compiler-cache workaround

The initial plain `forge build` returned `Error: Read-only file system (os error 30)`.
Using workspace-local cache variables did not resolve it. No configuration or
credentials outside the workspace were inspected or changed to investigate it.

The official 0.8.24 binary was downloaded temporarily into `test/scratch/` from
[ethereum/solc-bin](https://raw.githubusercontent.com/ethereum/solc-bin/gh-pages/linux-amd64/solc-linux-amd64-v0.8.24+commit.e11b9ed9).
Its SHA-256 matched the corresponding upstream
[release list](https://raw.githubusercontent.com/ethereum/solc-bin/gh-pages/linux-amd64/list.json):
`fb03a29a517452b9f12bcf459ef37d0a543765bb3bbc911e70a87d6a37c30d5f`.
Passing that exact compiler with `--use` allowed both build and tests to pass.
No compiler path is pinned in the project configuration and no binary is delivered.
The normal offline verifier must provide the configured Solidity 0.8.24 toolchain.

## Coverage and limits

`Claims.t.sol` has 26 tests; `Sweep.t.sol` has 15; `Deployment.t.sol` has 5.
They cover the required unlock/expiry boundary behavior, duplicate/error precedence,
events and records, bitmap isolation, optional ETH accounting and transfers,
owner/recipient failures, reentrancy by an authorized owner, and timestamp-independent
zero-argument deployment through a factory.

The supplied protected launch harness was read as an input. It is not part of
the shipped tests: its setup expects launch-stage environment values and the
owners harness references `floor/OwnerChecks.sol`, which was not among the supplied
files. No launch values were invented or read. The local deployment tests instead
rehearse the supplied runtime-size/forbidden-opcode rule and verify fixed ownership
and factory/origin rejection directly, without environment input.

No actual participant dataset was supplied. Success-path tests run the exact
runtime bytecode with only the root constant swapped (vm.etch) for a known 8-leaf
test tree and claim with genuine non-empty proofs; empty proofs (including the public
root) are shown to revert `InvalidProof` on both the fixture and the deployed root. This does not establish
the intended eight participants' eligibility. The specified API limitation is
fully described in `README.md` and `docs/SECURITY.md`.

Foundry lint diagnostics were reviewed and documented in `docs/SECURITY.md`.
No Slither, Mythril, independent audit, Sepolia transaction, explorer verification,
or live deployment claim is included. Deployment address, transaction and dataset
remain explicitly absent. No result or missing input was fabricated.

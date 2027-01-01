# Security policy

RateCue is a development preview. Security fixes are made on `main`; there are no maintained release branches.

## Reporting a vulnerability

Report vulnerabilities privately through GitHub's [private vulnerability reporting](https://github.com/troylefevre65/RateCue/security/advisories/new). That form takes a GitHub account. Without one, write to [ratecue@icloud.com](mailto:ratecue@icloud.com) instead. Do not open a public issue for a suspected vulnerability.

Include the affected revision, macOS version, the minimal steps to reproduce, and the impact you observed. Redact track identifiers, personal file paths, device UIDs, and credentials.

## Scope

In scope:

- The menu bar app, the bundled `ratecue` CLI, and the local app exchange used by the CLI and MCP helper.
- The experimental MCP helper, including any way to reach control tools without `RATECUE_MCP_ALLOW_CONTROL=1` or to bypass the output allowlist.
- Diagnostics or traces that leak track titles, paths, device identifiers, or other private data despite their documented redaction.
- Any path by which an estimate triggers a device write.
- The log helper: any way for an account that is not an administrator to change what its launch daemon runs or where it writes, to have RateCue read a helper file that root did not write, or to read through it anything other than the Music records its predicate matches.
- The update check: any way for an answer from the network to make RateCue open an address outside the project's release pages, or download or run anything.

Out of scope:

- The local app exchange does not authenticate other processes running as the same user; see [MCP-SPECIFICATION.md](MCP-SPECIFICATION.md).
- Behavior of third-party model servers configured with `Scripts/local-agent.py`.
- Builds made from source are not notarized. The release download is signed with a Developer ID and notarized from 0.9.4. Neither has an updater. The update check reports a newer release and installs nothing.

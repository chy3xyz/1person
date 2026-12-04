/**
 * The commands the download page teaches, in the order they have to run.
 *
 * The CLI is flat — there is no single "setup" command. Logging in, minting
 * a workspace-bound daemon token and running the daemon are three separate
 * commands.
 *
 * The binary is called `1person` because that is the name the install
 * command puts on PATH. The CLI calls itself `1p` when it is built from
 * source, so the source-build name would be "command not found" on the
 * machine the user just installed it on.
 */
export const INSTALL_CMD =
  "curl -fsSL https://raw.githubusercontent.com/chy3xyz/1person/main/scripts/install.sh | bash";
export const LOGIN_CMD = "1person login --email you@example.com";
export const PAIR_CMD = "1person pair --workspace_id <workspace-uuid>";
export const DAEMON_CMD = "1person daemon --runtime_id <runtime-uuid>";

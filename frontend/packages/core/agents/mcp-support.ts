// The set of runtime providers whose backend reads `agent.mcp_config` and
// forwards MCP servers to the underlying CLI. The MCP config tab is hidden
// for every other provider so a user can't save a value the runtime will
// silently ignore.
//
// The list is empty on purpose. It was carried over from the Go server —
// `server/pkg/agent/` read `ExecOptions.McpConfig`, and
// `server/internal/daemon/execenv/` materialised it for the CLIs that do
// not receive it through ExecOptions — and it was never checked against
// the Zig backend:
//
//   * the server reads `agent.mcp_config` and ships it in the task
//     payload, so the value survives the round trip and reads as saved;
//   * the daemon does run the agent CLI (`agent_exec.runAgent`), but the
//     request it builds carries the prompt, the model, the custom
//     arguments and the custom environment — there is no field for an MCP
//     configuration, so the payload's `mcp_config` is dropped on the way;
//   * nothing else in the backend materialises it.
//
// The tab therefore offered a config that no runtime consumed. Hiding it
// is the honest state. When the run request grows an MCP field, add the
// providers here — this gate is the only thing that has to change.
const MCP_SUPPORTED_PROVIDERS = new Set<string>([]);

export function providerSupportsMcpConfig(provider: string | undefined | null): boolean {
  if (!provider) return false;
  return MCP_SUPPORTED_PROVIDERS.has(provider);
}

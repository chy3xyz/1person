// @vitest-environment jsdom

import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { Agent, AgentRuntime } from "@1person/core/types";
import { I18nProvider } from "@1person/core/i18n/react";
import enCommon from "../../locales/en/common.json";
import enAgents from "../../locales/en/agents.json";

const TEST_RESOURCES = { en: { common: enCommon, agents: enAgents } };

// AgentOverviewPane pulls in ActorIssuesPanel which in turn touches the api
// layer. The test only cares about which top-of-pane tab buttons render,
// not what each tab does, so we stub the heavy children.
vi.mock("./tabs/activity-tab", () => ({
  ActivityTab: () => <div>activity-tab</div>,
}));
vi.mock("./tabs/instructions-tab", () => ({
  InstructionsTab: () => <div>instructions-tab</div>,
}));
vi.mock("./tabs/skills-tab", () => ({
  SkillsTab: () => <div>skills-tab</div>,
}));
vi.mock("./tabs/env-tab", () => ({
  EnvTab: () => <div>env-tab</div>,
}));
vi.mock("./tabs/custom-args-tab", () => ({
  CustomArgsTab: () => <div>custom-args-tab</div>,
}));
vi.mock("./tabs/mcp-config-tab", () => ({
  McpConfigTab: () => <div>mcp-config-tab</div>,
}));
vi.mock("./tabs/integrations-tab", () => ({
  IntegrationsTab: () => <div>integrations-tab</div>,
}));
vi.mock("./tabs/local-directory-tab", () => ({
  LocalDirectoryTab: () => <div>local-directory-tab</div>,
}));
vi.mock("../../common/actor-issues-panel", () => ({
  ActorIssuesPanel: () => <div>actor-issues-panel</div>,
}));

// The pane now reads workspace context to decide whether the Integrations
// tab is worth showing (it queries Lark installations to learn whether the
// deployment has the feature configured). Provide a stable workspace id and
// a listing query backed by a ref so each test can flip `configured`.
const larkListingRef = vi.hoisted(() => ({
  current: { installations: [] as unknown[], configured: false },
}));
vi.mock("@1person/core/hooks", () => ({
  useWorkspaceId: () => "ws-1",
}));
vi.mock("@1person/core/lark", () => ({
  larkInstallationsOptions: () => ({
    queryKey: ["lark", "installations"],
    queryFn: () => Promise.resolve(larkListingRef.current),
  }),
}));

import { AgentOverviewPane } from "./agent-overview-pane";

const baseAgent: Agent = {
  id: "agent-1",
  workspace_id: "ws-1",
  runtime_id: "runtime-1",
  name: "Agent",
  description: "",
  instructions: "",
  avatar_url: null,
  runtime_mode: "local",
  runtime_config: {},
  custom_args: [],
  visibility: "workspace",
  status: "idle",
  max_concurrent_tasks: 1,
  model: "",
  owner_id: "user-1",
  skills: [],
  created_at: "2026-05-28T00:00:00Z",
  updated_at: "2026-05-28T00:00:00Z",
  archived_at: null,
  archived_by: null,
};

function makeRuntime(provider: string): AgentRuntime {
  return {
    id: "runtime-1",
    workspace_id: "ws-1",
    daemon_id: null,
    name: "Runtime",
    runtime_mode: "local",
    provider,
    launch_header: "",
    status: "online",
    device_info: "",
    metadata: {},
    owner_id: null,
    visibility: "private",
    last_seen_at: null,
    created_at: "2026-05-28T00:00:00Z",
    updated_at: "2026-05-28T00:00:00Z",
  };
}

function renderPane(runtimes: AgentRuntime[]) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  return render(
    <I18nProvider locale="en" resources={TEST_RESOURCES}>
      <QueryClientProvider client={queryClient}>
        <AgentOverviewPane
          agent={baseAgent}
          runtimes={runtimes}
          onUpdate={vi.fn().mockResolvedValue(undefined)}
        />
      </QueryClientProvider>
    </I18nProvider>,
  );
}

beforeEach(() => {
  larkListingRef.current = { installations: [], configured: false };
});

describe("AgentOverviewPane MCP tab visibility", () => {
  it.each([
    ["Claude", "claude"],
    ["Codex", "codex"],
    ["Cursor", "cursor"],
    ["Hermes", "hermes"],
    ["Kimi", "kimi"],
    ["Kiro", "kiro"],
    ["OpenCode", "opencode"],
    ["OpenClaw", "openclaw"],
  ])("hides the MCP tab for the %s runtime", (_label, provider) => {
    // No runtime consumes `agent.mcp_config` yet: the daemon drops the
    // config before it reaches the agent CLI, so a config saved here
    // would be stored and then ignored. Offering the tab was an empty
    // promise.
    renderPane([makeRuntime(provider)]);
    expect(
      screen.queryByRole("button", { name: /^MCP$/i }),
    ).not.toBeInTheDocument();
  });

  it("hides the MCP tab for providers that never supported it", () => {
    renderPane([makeRuntime("gemini")]);
    expect(
      screen.queryByRole("button", { name: /^MCP$/i }),
    ).not.toBeInTheDocument();
  });

  it("hides the MCP tab when the runtime row hasn't loaded yet", () => {
    // Empty runtimes[] mimics the brief window between the page mounting
    // and the runtimes query resolving. The default is hidden: the tab
    // promises a config that no runtime reads, so showing it — even
    // briefly — is the wrong promise.
    renderPane([]);
    expect(
      screen.queryByRole("button", { name: /^MCP$/i }),
    ).not.toBeInTheDocument();
  });
});

describe("AgentOverviewPane Integrations tab visibility", () => {
  it("shows the Integrations tab once the deployment has Lark configured", async () => {
    larkListingRef.current = { installations: [], configured: true };
    renderPane([makeRuntime("claude")]);
    expect(
      await screen.findByRole("button", { name: /^Integrations$/i }),
    ).toBeInTheDocument();
  });

  it("hides the Integrations tab when Lark is not configured", () => {
    // Default ref is configured:false; the tab must not appear on
    // deployments without the integration, which are the common case.
    renderPane([makeRuntime("claude")]);
    expect(
      screen.queryByRole("button", { name: /^Integrations$/i }),
    ).not.toBeInTheDocument();
  });
});

describe("AgentOverviewPane Local Directory tab visibility", () => {
  it.each([
    ["Claude", "claude"],
    ["Codex", "codex"],
    ["OpenCode", "opencode"],
  ])(
    "shows the Local Directory tab when the agent runs on the %s runtime",
    (_label, provider) => {
      // The daemon reads `runtime_config.local_path` when it claims a task,
      // so the binding is meaningful on any runtime a paired daemon runs.
      renderPane([makeRuntime(provider)]);
      expect(
        screen.getByRole("button", { name: /^Local Directory$/i }),
      ).toBeInTheDocument();
    },
  );

  it("hides the Local Directory tab on a hosted runtime", () => {
    // "auto" is what a runtime the daemon cannot run is registered as. A
    // binding saved there would be silently ignored at task time.
    renderPane([makeRuntime("auto")]);
    expect(
      screen.queryByRole("button", { name: /^Local Directory$/i }),
    ).not.toBeInTheDocument();
  });

  it("hides the Local Directory tab until the runtime row has loaded", () => {
    // The tab depends on the runtime's provider. Showing it before the
    // row arrives would let a user save a binding onto a runtime that
    // turns out to ignore it.
    renderPane([]);
    expect(
      screen.queryByRole("button", { name: /^Local Directory$/i }),
    ).not.toBeInTheDocument();
  });
});

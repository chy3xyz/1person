import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { render } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { I18nProvider } from "@1person/core/i18n/react";
import { configStore } from "@1person/core/config";
import enCommon from "../../locales/en/common.json";
import enRuntimes from "../../locales/en/runtimes.json";
import { ConnectRemoteDialog } from "./connect-remote-dialog";

const TEST_RESOURCES = { en: { common: enCommon, runtimes: enRuntimes } };

vi.mock("@1person/core/hooks", () => ({
  useWorkspaceId: () => "ws-test",
}));

vi.mock("@1person/core/paths", () => ({
  paths: {
    workspace: () => ({
      agents: () => "/agents",
      runtimeDetail: () => "/runtimes/rt-test",
    }),
  },
  useWorkspaceSlug: () => "workspace-test",
}));

vi.mock("@1person/core/auth", () => ({
  useAuthStore: (sel: (s: { user: { email: string } | null }) => unknown) =>
    sel({ user: { email: "me@example.com" } }),
}));

const useWSEventMock = vi.fn();

vi.mock("@1person/core/realtime", () => ({
  useWSEvent: (event: string, handler: unknown) =>
    useWSEventMock(event, handler),
}));

vi.mock("../../navigation", () => ({
  useNavigation: () => ({ push: vi.fn() }),
}));

function resetConfigStore() {
  configStore.setState({
    cdnDomain: "",
    allowSignup: true,
    googleClientId: "",
    daemonServerUrl: "",
    daemonAppUrl: "",
    workspaceCreationDisabled: false,
  });
}

function renderDialog(config?: {
  daemonServerUrl?: string;
  daemonAppUrl?: string;
}) {
  resetConfigStore();
  if (config) {
    configStore.getState().setDaemonConfig(config);
  }
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={qc}>
      <I18nProvider locale="en" resources={TEST_RESOURCES}>
        <ConnectRemoteDialog onClose={vi.fn()} />
      </I18nProvider>
    </QueryClientProvider>,
  );
}

const ligatureClasses = [
  "[font-variant-ligatures:none]",
  "[font-feature-settings:'liga'_0]",
];

describe("ConnectRemoteDialog", () => {
  it("subscribes to the event name the server actually publishes", () => {
    // The server publishes `daemon:status_changed` (see
    // backend/zserver/src/modules/daemon/service.zig). The client
    // dispatches on an exact type-string match, so subscribing to any
    // other name is a subscription that never fires — the dialog would
    // sit on "waiting for your computer" forever.
    renderDialog();

    const subscribed = useWSEventMock.mock.calls.map((call) => call[0]);
    expect(subscribed).toContain("daemon:status_changed");
    expect(subscribed).not.toContain("daemon:register");
  });

  it("teaches the three commands the CLI actually has", () => {
    const { baseElement } = renderDialog();

    // The CLI is flat: login, pair and daemon are three separate
    // commands. There is no `setup` command, and no `daemon status` or
    // `daemon logs` subcommand.
    expect(baseElement).toHaveTextContent(
      "1person login --server_url https://api.1person.xyz --email me@example.com",
    );
    expect(baseElement).toHaveTextContent(
      "1person pair --workspace_id <workspace-uuid>",
    );
    expect(baseElement).toHaveTextContent(
      "1person daemon --runtime_id <runtime-uuid>",
    );
    expect(baseElement).not.toHaveTextContent("1person setup");
    expect(baseElement).not.toHaveTextContent("1person daemon start");
    expect(baseElement).not.toHaveTextContent("1person daemon status");
    expect(baseElement).not.toHaveTextContent("1person daemon logs");
    expect(baseElement).not.toHaveTextContent("1person config set");
    expect(baseElement).not.toHaveTextContent("1person login --token");
  });

  it("uses the binary name the install step actually produces", () => {
    const { baseElement } = renderDialog();

    // The dialog's first step runs the install script, which puts the
    // binary on PATH as `1person`. The CLI calls itself `1p` when it is
    // built from source, so the commands have to use the installed name —
    // `1p` would be "command not found" on the machine the user just set
    // up.
    expect(baseElement).not.toHaveTextContent("1p login");
    expect(baseElement).not.toHaveTextContent("1p pair");
    expect(baseElement).not.toHaveTextContent("1p daemon");
  });

  it("uses the self-host server URL from runtime config", () => {
    const { baseElement } = renderDialog({
      daemonServerUrl: "https://api.example.com/",
      daemonAppUrl: "https://app.example.com/",
    });

    expect(baseElement).toHaveTextContent(
      "1person login --server_url https://api.example.com --email me@example.com",
    );
    // The CLI never stores an app URL, so it must not appear in the
    // command — the old `config set app_url` line had nothing behind it.
    expect(baseElement).not.toHaveTextContent("https://app.example.com");
  });

  it("disables font ligatures in the command code", () => {
    const { baseElement } = renderDialog();

    const code = Array.from(baseElement.querySelectorAll("code")).find((node) =>
      node.textContent?.includes("1person login"),
    );

    expect(code).toHaveClass(...ligatureClasses);
  });

  it("disables font ligatures in the troubleshooting command code", () => {
    const { baseElement } = renderDialog();

    const code = Array.from(baseElement.querySelectorAll("code")).find((node) =>
      node.textContent?.includes("1person config"),
    );

    expect(code).toHaveClass(...ligatureClasses);
  });
});

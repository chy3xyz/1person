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

  it("uses cloud setup commands by default", () => {
    const { baseElement } = renderDialog();

    expect(baseElement).toHaveTextContent("1person setup");
    expect(baseElement).not.toHaveTextContent("1person setup self-host");
    expect(baseElement).toHaveTextContent(
      "1person config set server_url https://api.1person.xyz",
    );
    expect(baseElement).toHaveTextContent(
      "1person config set app_url https://1person.xyz",
    );
  });

  it("uses self-host daemon URLs from runtime config", () => {
    const { baseElement } = renderDialog({
      daemonServerUrl: "https://api.example.com/",
      daemonAppUrl: "https://app.example.com/",
    });

    expect(baseElement).toHaveTextContent(
      "1person setup self-host --server-url https://api.example.com --app-url https://app.example.com",
    );
    expect(baseElement).toHaveTextContent(
      "1person config set server_url https://api.example.com",
    );
    expect(baseElement).toHaveTextContent(
      "1person config set app_url https://app.example.com",
    );
  });

  it("disables font ligatures in setup command code", () => {
    const { baseElement } = renderDialog();

    const setupCode = Array.from(baseElement.querySelectorAll("code")).find((node) =>
      node.textContent?.includes("1person setup"),
    );

    expect(setupCode).toHaveClass(...ligatureClasses);
  });

  it("disables font ligatures in fallback token command code", () => {
    const { baseElement } = renderDialog();

    const tokenCode = Array.from(baseElement.querySelectorAll("code")).find((node) =>
      node.textContent?.includes("1person login --token <YOUR_TOKEN>"),
    );

    expect(tokenCode).toHaveClass(...ligatureClasses);
  });
});

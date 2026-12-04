"use client";

import { useState } from "react";
import { Check, Copy, Terminal } from "lucide-react";
import { Card, CardContent } from "@1person/ui/components/ui/card";
import { CODE_LIGATURE_CLASS } from "@1person/ui/lib/code-style";
import { cn } from "@1person/ui/lib/utils";
import { copyText } from "@1person/ui/lib/clipboard";
import { useT } from "../../i18n";

const INSTALL_CMD =
  "curl -fsSL https://raw.githubusercontent.com/chy3xyz/1person/main/scripts/install.sh | bash";
const LOGIN_CMD = "1person login --email you@example.com";
const PAIR_CMD = "1person pair --workspace_id <workspace-uuid>";
const DAEMON_CMD = "1person daemon --runtime_id <runtime-uuid>";

function CopyButton({ text }: { text: string }) {
  const { t } = useT("onboarding");
  const [copied, setCopied] = useState(false);

  const handleCopy = () => {
    void copyText(text).then((ok) => {
      if (!ok) return;
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    });
  };

  return (
    <button
      type="button"
      onClick={handleCopy}
      className="shrink-0 rounded p-1 text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
      aria-label={t(($) => $.cli_install.copy_aria)}
    >
      {copied ? (
        <Check className="h-3.5 w-3.5 text-success" />
      ) : (
        <Copy className="h-3.5 w-3.5" />
      )}
    </button>
  );
}

function Step({ n, label, cmd }: { n: number; label: string; cmd: string }) {
  return (
    <div>
      <p className="mb-1.5 text-xs font-medium text-foreground">
        {n}. {label}
      </p>
      <div className="flex items-start gap-2 rounded-lg bg-muted px-3 py-2.5 font-mono text-sm">
        <Terminal className="mt-0.5 h-3.5 w-3.5 shrink-0 text-muted-foreground" />
        <code
          className={cn(
            "min-w-0 flex-1 whitespace-pre-wrap break-all",
            CODE_LIGATURE_CLASS,
          )}
        >
          {cmd}
        </code>
        <CopyButton text={cmd} />
      </div>
    </div>
  );
}

/**
 * CLI install instructions — the commands that connect a machine, in the
 * order they have to run.
 *
 * The CLI is flat, so there is no single "setup" command: `login`
 * authenticates with an email verification code, `pair` mints a daemon
 * token for one workspace, and `daemon` runs the worker loop in the
 * foreground. Hardcoded because there's nothing environmental to infer —
 * the server URL and the email are the caller's to fill in.
 *
 * The binary is called `1person` here because that is the name step 1 puts
 * on PATH. The CLI calls itself `1p` when it is built from source, so the
 * source-build name would be "command not found" on the machine the user
 * just installed it on.
 */
export function CliInstallInstructions() {
  const { t } = useT("onboarding");
  return (
    <Card className="w-full">
      <CardContent className="space-y-4 pt-4">
        <p className="text-xs leading-[1.55] text-muted-foreground">
          {t(($) => $.cli_install.intro)}
        </p>
        <Step n={1} label={t(($) => $.cli_install.step1_label)} cmd={INSTALL_CMD} />
        <Step n={2} label={t(($) => $.cli_install.step2_label)} cmd={LOGIN_CMD} />
        <Step n={3} label={t(($) => $.cli_install.step3_label)} cmd={PAIR_CMD} />
        <Step n={4} label={t(($) => $.cli_install.step4_label)} cmd={DAEMON_CMD} />
      </CardContent>
    </Card>
  );
}

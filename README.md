# Quota

**Track AI usage across OpenAI, Anthropic and Google on your Mac.** Quota shows how much capacity you have left, when limits reset and which account has the most room for your next task. You can also review token history, API costs and subscription billing details in one place.

[Download Quota for macOS](https://github.com/josephbergvinson-projects/Quota/releases/latest) · [Connect an account](#connect-an-account) · [Build from source](#build-from-source)

## What you can track

| Provider | Choose in Add Account | How it updates | What you see |
| --- | --- | --- | --- |
| OpenAI | ChatGPT Plus or Pro | Automatic via Codex | Codex limits, resets, credits, banked resets and daily token activity |
| OpenAI | OpenAI API organization | Automatic via Admin API key | Completions tokens and requests, usage by model and organization costs |
| Anthropic | Claude Pro or Max | Automatic via Claude Code | Five-hour and weekly limits, model-specific limits, extra usage and spending cap when reported |
| Anthropic | Anthropic API organization | Automatic via Admin API key | Message tokens, usage by model and reported costs excluding Priority Tier |
| Google | Google Antigravity | Automatic via Antigravity CLI | Separate Gemini and Claude/GPT limits, remaining percentages and reset times |
| Google | Google Gemini Apps | Paste or enter a reading | Current and weekly limits, reset times and optional Google AI credit balance |
| Google | Google AI Ultra · Coding agents | Enter a reading from a participating agent | One shared monthly allowance and an optional reset time |

You can use any combination of these accounts. A subscription and an API organization have separate usage records. Quota leaves missing values unavailable and never sends a billable prompt to measure capacity.

## Install or upgrade

1. Download the universal ZIP from the [latest release](https://github.com/josephbergvinson-projects/Quota/releases/latest). It runs on Apple silicon and Intel Macs with macOS 14 or later.
2. Quit any running copy of Quota, expand the ZIP and move `Quota.app` to `/Applications` or `~/Applications`. Replacing the app preserves your local accounts and history.
3. Open Quota. The build is ad-hoc signed and lacks Apple notarization. If macOS blocks it, verify the download and follow [Apple’s instructions for opening a trusted app](https://support.apple.com/en-us/102445) under **System Settings → Privacy & Security**.

To check the download, save the matching `.sha256` file beside the ZIP. In Terminal, run the following from that folder, replacing the version with the one you downloaded.

```sh
shasum -a 256 -c Quota-1.3.1-macOS-universal.zip.sha256
```

**Before adding Google accounts**, keep a copy of `~/Library/Application Support/Quota/quota-data.json` if you might downgrade. Versions before 1.3 cannot read Google account types. To roll back, quit Quota, keep a separate copy of the current file, then restore the previous app and the pre-Google history file.

## Connect an account

Choose **Add Account** (⌘N), select a type, give it a name and follow the connection instructions. Install only the clients you need. Quota can accept manual readings and connect to API organizations without any local AI client.

### OpenAI

- **ChatGPT Plus and Pro.** Install the [ChatGPT Mac app](https://openai.com/chatgpt/desktop/), Codex app or [Codex CLI](https://developers.openai.com/codex/cli/). Choose **Connect ChatGPT** and complete browser sign-in. Each account gets a separate local Codex profile.
- **Limits.** Quota shows the regular weekly Codex limit and, for Plus, the five-hour limit when reported. Other ChatGPT features such as voice and images have their own limits. Spark and unrelated model limits are excluded from account recommendations. Plus, Pro 100, Pro 200 and Pro 500 are plan labels. Business, Team, Enterprise and education plans are unsupported.
- **Credits.** Paid usage credits and earned banked resets appear separately. Quota shows the number of available resets and any reported expiry dates.
- **API organization.** Use an organization owner’s Admin API key. You can supply an organization ID. Quota reads 30 days of completions usage and organization costs. A project key cannot access those reports.

See [Codex account and usage methods](https://developers.openai.com/codex/app-server/), [Codex authentication](https://developers.openai.com/codex/auth/), [organization usage](https://developers.openai.com/api/reference/typescript/resources/admin/subresources/organization/subresources/usage) and [costs](https://developers.openai.com/api/reference/typescript/resources/admin/subresources/organization/subresources/usage/methods/costs).

### Anthropic

- **Claude Pro and Max.** Install [Claude Desktop](https://claude.ai/download) or a current [Claude Code client](https://code.claude.com/docs/en/quickstart) signed by Anthropic. Choose **Connect Claude** and sign in with your Claude account. If the browser cannot return automatically, use the code option in the same sign-in window.
- **Limits.** The five-hour and all-model weekly limits determine remaining capacity. Expand **Model-specific limits** to see any other reported windows. Claude Code supplies no daily subscription token history or banked resets to Quota.
- **Extra usage.** Quota shows reported spend and the monthly cap, including CAD when supplied. For any prepaid balance, check **Claude Settings → Usage**.
- **API organization.** Use an Anthropic Admin API key for your Claude Console organization. Quota reads 30 days of message usage and costs. The cost report excludes Priority Tier charges.

See [Claude Code authentication](https://code.claude.com/docs/en/authentication), [profile configuration](https://code.claude.com/docs/en/env-vars), [Pro and Max access](https://support.claude.com/en/articles/11145838-use-claude-code-with-your-pro-or-max-plan), the [Admin API](https://platform.claude.com/docs/en/manage-claude/admin-api) and [usage and cost reports](https://platform.claude.com/docs/en/manage-claude/usage-cost-api).

### Google

One Google AI plan can have several independent limits. Add the products you use. Quota does not track Gemini API usage or require a Gemini API key.

- **Antigravity.** Install [Google’s signed Antigravity CLI](https://antigravity.google/docs/getting-started/?tab=cli) version 1.5.30 or later. Run `agy login` if needed, then choose **Connect Antigravity**. Quota checks the current personal Google account before and after [reading limits](https://antigravity.google/docs/cli/commands/usage/). The card separates Gemini from Claude/GPT. Only Gemini counts toward the recommendation.
  - If a refresh times out, Quota retries once. Choose **Refresh** to try again. **Last verified** identifies the last account Quota verified during this session. Failed refreshes keep the previous reading out of recommendations.
  - If you’re signed out, open the account and choose **Reconnect Antigravity** beside **Refresh**. [Sign in through the browser](https://antigravity.google/docs/install/?tab=cli) with the original Google account. The CLI shares this sign-in with Quota. Switching accounts pauses updates for the original connection until you switch back.
- **Gemini Apps.** Choose **Record Usage**. Copy the **Current usage** and **Weekly limit** rows from [Gemini Usage Limits](https://gemini.google.com/usage) in English and select **Paste**, or type the percentages **used**. Review reset times in your Mac’s time zone. You can enter the shared credit balance from [Google One](https://one.google.com/ai/activity). Choose **Save Reading**. Blank fields stay unavailable for that reading.
- **Ultra coding agents.** [Google’s pilot](https://aistudio.google.com/docs/google-ai-plan-in-other-apps) runs through 9 January 2027. Sign in through a participating agent. Add one entry for all participating apps on that plan, then use **Record Usage** to enter the monthly percentage **remaining**. Include a reset only when the agent supplies it. This allowance is separate from Gemini Apps and both groups in Antigravity.

## Using Quota

**Overview** shows the latest capacity for each account. The recommendation ranks eligible accounts by the percentage left in their most constrained active limit. Quota excludes manual readings, stale data, failed refreshes, and duplicate or unverified subscription identities. Organization reports generally lack a live remaining allowance.

**Refresh All** (⌘R) updates connected accounts. Quota also refreshes on launch and every 15 minutes by default. In **Settings**, choose 5, 15, 30 or 60 minutes, or turn off the interval. Manual entries keep their recorded time. A failed refresh leaves the last saved reading visible. Readings older than six hours are marked stale.

**Reset Planner** (⌘2) shows today and the next seven days in your Mac’s time zone. Select an account to inspect individual limits. A newer reading can move or remove a future reset. Quota never extrapolates a repeating schedule. Windows that start on first use appear under **Available now**. Banked reset expiries stay on Overview and account details because they affect saved resets.

**Usage history** shows daily or cumulative activity over 7 days, 30 days or all reported history. Token charts include only accounts that supply daily data. The all-time view merges overlapping reports without counting the same day twice. The chart splits cached input, uncached input and output when providers supply those figures.

**Edit Billing Details** lets you record a subscription’s invoice plan, renewal date and cost per billing cycle in CAD. These optional fields stay on your Mac. Quota does not infer charges or advance renewal dates. If several Google entries share one subscription, record its cost once.

## Privacy and storage

- Accounts, optional billing details and readings live in `~/Library/Application Support/Quota/quota-data.json`. Use **Settings → Show Data Folder in Finder** to locate the file. Quota keeps history on this Mac without telemetry or cloud sync. Refreshing contacts the relevant provider.
- Quota keeps raw provider identities and reported plan labels in memory. It saves the account type and a digest of the Antigravity identity to prevent mixing histories. Manual Google entries store the figures you save. Quota does not reuse browser cookies or scrape private web endpoints.
- Codex and Claude Code manage their own credentials in isolated profiles. Claude Code may use its restricted credentials file as a fallback to Keychain. Antigravity uses the CLI’s current sign-in. Quota stores API organization keys in macOS Keychain, outside the history file.
- **Remove Account** deletes that account’s local readings. Quota first signs out and removes an isolated Codex or Claude profile, or deletes the organization key. If cleanup fails, the account stays visible for a retry. Removing a Google entry leaves the shared Google login active. Removing an account does not cancel a subscription.

## Build from source

The source installer requires macOS 15.6 or later, full Xcode 26 or later and Swift 6.2 or later. Open Xcode once to finish setup. The prebuilt ZIP works on macOS 14 without Xcode.

```sh
git clone https://github.com/josephbergvinson-projects/Quota.git
cd Quota
make install
```

The installer builds, ad-hoc signs and opens `~/Applications/Quota.app`. It leaves the system-wide developer directory unchanged. To update a clean checkout, quit Quota, run `git pull --ff-only` and repeat `make install`. macOS may ask for Keychain access again after rebuilding.

| Command | Purpose |
| --- | --- |
| `make build` | Compile a debug build |
| `make test` | Run the core test suite |
| `make run` | Install and open a debug app |
| `make app CONFIGURATION=release` | Install a release build without opening it |
| `make dev` | Run from Terminal until you press Control-C |

You can also open `Package.swift` in Xcode and select the `Quota` executable. The Swift package uses Apple frameworks without third-party runtime libraries.

- **QuotaCore** contains provider connectors, account and usage models, networking, persistence and analytics. Providers map reports into `UsageSnapshot` and `QuotaWindow` values. The local Codex and Claude Code reporting interfaces can change independently of Quota.
- **Quota** contains the SwiftUI and AppKit interface. It caches chart and planner results until their inputs change. Refresh All groups nearby replies into atomic saves and reuses unchanged history to keep large accounts responsive.
- The [release workflow](.github/workflows/release.yml) tests tagged source, builds both Mac architectures, verifies the signed app after unpacking and publishes the ZIP with its SHA-256 checksum.

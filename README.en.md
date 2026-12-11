# claude-quota-bubble (额度气泡)

[简体中文](./README.md) · [English](./README.en.md)

A little character that sits in the corner of your Windows desktop and shows **how much of your Claude plan quota is left**. When Claude Code needs your approval, or finishes a reply, she pops up a bubble to let you know.

> A personal project, not an official Anthropic product and not affiliated with Anthropic. The widget's interface and quotes are in Chinese for now.

![Seven expressions](docs/expressions.png)

## Features

- **Quota at a glance**: click the character to see the remaining percentage of your 5-hour and 7-day limits and when they reset; refreshes every 5 minutes by default (skipped while the data is still fresh from Claude Code)
- **Poke her**: click again while a bubble is open and she says something; poke rapidly and she switches to her "stop poking me" lines
- **Notifications**: an amber bubble when Claude Code asks for permission, a green one when a reply is done, each with its own sound
- **Small talk**: says something every now and then, picked by situation (late night, low quota, weekend…); quotes are editable in Settings
- **Two placements**: anywhere on the desktop, or only inside the Claude desktop app window, following it around
- **Expressions**: ships with a Claude-chan set of seven expressions (idle / poked / happy / checking / worried / empty / sleepy); swap in your own art and sounds if you like
- **Quiet**: reads no credentials, no conversations, makes no network requests of its own; quota comes from your local Claude Code

## Install

Requires Windows 10 / 11 and Claude Code signed in with a Pro or Max plan.

1. Download the zip from [Releases](../../releases) and extract all of it
2. Double-click `安装额度气泡.cmd` (install)
3. Right-click the character → **设置…** (Settings) to change size, character, sounds and quotes

To turn it off, double-click `停用额度气泡.cmd` (uninstall). Install and uninstall only touch this project's own entries in `~/.claude/settings.json`, and back it up first.

## Character art

The bundled Claude-chan expressions were generated with GPT Image 2.5: an idle image first, then the other six edited from it changing only the face and hands, so the head and outfit don't jump when she switches. The look is based on Claude-chan fan designs circulating online (orange curly hair, daisy hair ornament); the images themselves are newly generated. If you are an original artist and would like them removed, please open an issue.

## Credits

| | |
| :- | :- |
| Built by | Claude Opus 5.5 |
| Character art & icons | GPT Image 2.5 |
| Quotes & UI design | Gemini (`gemini-4-neon`) |
| Code & security review | GPT (`gpt-6.2-sol`) |
| UX & visual review | Gemini (`gemini-4-neon`) |
| Final review | human |

Interaction inspired by [GPT-Niang](https://github.com/T7moris/GPT-Niang) and [DeepSeek-Balance-Whale-Widget](https://github.com/MeteorNOX/DeepSeek-Balance-Whale-Widget); the code is written from scratch. Built-in sounds are synthesized by `tools/make-sounds.py`.

## License

Code is under the [MIT License](LICENSE). The character art in `app/characters/` and the images in `app/icons/` and `docs/` are **not** covered by the MIT License; they are for use with this project only. Please don't sell or redistribute them separately. "Claude" is a trademark of Anthropic, used here only to say who this tool is for.

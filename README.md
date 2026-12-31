# GDGPT — Godot GPT Integration

GDGPT is a Godot 4 editor plugin that adds an OpenAI-powered assistant to the script editor.

## Features in this development branch

- **Chat** — multi-turn editor chat using the OpenAI Responses API.
- **Help** — explain likely problems in selected GDScript.
- **Summary** — generate comments for selected GDScript.
- **Action** — ask for a code change using the prompt box and selected GDScript as context.
- **Local settings** — configure the API key, model ID, and output-token limit from the editor.
- **Safer defaults** — API key is stored in Godot's user data directory, not in the project folder; API requests set `store: false`.

## Requirements

- Godot 4.x editor.
- An OpenAI API key with API access and billing configured as needed.
- Internet access from the computer running Godot.
- Access to the model configured in the plugin settings.

The default model ID is `gpt-6.3-astra`. Availability can depend on the API project/account. You can change the model ID in the settings window.

## Install

1. Copy the `addons/GPTIntegration` folder into the `addons` folder of your Godot project.
2. In Godot, open **Project > Project Settings > Plugins**.
3. Enable **Godot GPT Integration**.
4. Open **Project > Tools > GPT Chat Settings**.
5. Enter your API key and model ID, then save.
6. Open a GDScript file. The **GDGPT** dock should appear on the left.

## Use

- Type a message and press **Chat** for a normal conversation.
- Select GDScript, then press **Help** to ask for an explanation or debugging guidance.
- Select GDScript, then press **Summary** to insert generated comments before the selection.
- For **Action**, select the code to use as context, type an instruction in the prompt box, then press **Action**. Generated code is inserted after the selected block.

Generated code is not executed automatically. Review it before running your project or committing changes. Use Undo if you do not want an insertion.

## API and privacy notes

- Requests go directly from the Godot editor to `https://api.openai.com/v1/responses`.
- The plugin sends `store: false` and keeps chat history in editor memory for the current plugin session only.
- The API key is stored locally in `user://gdgpt_settings.cfg`. Godot ConfigFile does not encrypt this file. Keep access to your device/account protected and never commit or share this file.
- Never embed a personal API key in a game client or distribute it with a project. A public game/app should call a protected server-side service instead.
- API use may incur charges according to the account's model and pricing.
- The plugin does not execute generated scripts, inspect the whole project automatically, or modify files outside the open script editor.

## Compatibility status

This is an early Godot 4 update of the original uploaded plugin. It has not yet been runtime-tested in the Godot editor in this environment. Please test on a copy of a project first and report parse/runtime errors as issues.

## License

The original project license should be retained when redistributing this derivative. See the source project for its license terms.

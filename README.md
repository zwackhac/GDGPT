# GDGPT — Godot GPT Integration

A Godot 4 editor dock that connects to the OpenAI Responses API.

## Features
- In-editor chat with conversation history for the current editor session.
- Explain selected GDScript.
- Generate a suggested fix for selected GDScript.
- Add explanatory comments to selected GDScript.
- Generate a validated scene plan from a natural-language prompt.
- Preview generated scene hierarchy before applying it.
- Create supported Godot 3D nodes, primitive meshes, collision shapes, transforms and basic materials.
- Add the generated hierarchy as one undoable editor action.
- Analyze the current scene tree and suggest a safer organization plan.
- Configurable model and output-token limit.
- API key stored in Godot's per-user settings directory, not in the project repository.

## Install
1. Copy \`addons/GPTIntegration\` into the root of your Godot 4 project.
2. Open **Project → Project Settings → Plugins**.
3. Enable **GDGPT**.
4. Open **Project → Tools → GDGPT Settings**.
5. Enter an API key and a model ID enabled for your OpenAI API account.
6. The GDGPT dock appears on the left side of the editor.

## Scene Builder
1. Open a 3D scene in the Godot editor.
2. Enter a description in the prompt field, such as: "Create a simple player with a capsule mesh, collision shape and camera, plus a floor and directional light."
3. Press **Build Scene**.
4. Review the generated hierarchy in the preview dialog.
5. Press **Apply Scene** (the dialog's confirmation button) to add the group to the open scene.
6. Save the scene. Use Godot Undo to reverse the generated group if needed.

The first version intentionally supports a fixed list of built-in node types and primitive resources. It does not generate scripts, download assets, or run arbitrary code. The **Organize** action analyzes the current tree and returns recommendations; it does not move existing nodes automatically because reparenting can break NodePaths, signals, animation tracks, and scripts.

## API
Uses \`POST https://api.openai.com/v1/responses\` and reads text from the Responses API output structure.

## Security and cost
- Never commit or share your API key.
- The key is stored locally at \`user://gdgpt/settings.cfg\`.
- Requests are sent directly from the editor to OpenAI. API usage may incur charges.
- Do not ship a personal API key inside a game or public client. Use a protected server-side proxy for distributed applications.

## Compatibility
Target: Godot 4.x. The plugin has not yet been run in a Godot editor or validated by CI. Test it in your target Godot 4 version before relying on it.

## License
The uploaded source archive's license should be reviewed and included before redistribution. This repository's initial scaffold did not include a license file.

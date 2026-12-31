# GDGPT manual test checklist

Run these checks in a disposable Godot 4 project first. Do not start with a project that contains important work.

## Installation

- [ ] Copy addons/GPTIntegration into the project's addons directory.
- [ ] Open Project Settings > Plugins and enable Godot GPT Integration.
- [ ] Confirm the GDGPT dock appears and the editor does not report a parse error.
- [ ] Open Project > Tools > GPT Chat Settings.
- [ ] Save a test API key and a model ID available to the API account.
- [ ] Close and reopen the settings window; confirm the model ID and token limit persist.

## API

- [ ] Send a short Chat message and confirm a response appears in the dock.
- [ ] Send a follow-up message and confirm the previous chat turn is included.
- [ ] Try an invalid API key and confirm the plugin shows an API error instead of crashing.
- [ ] Check the editor output for unexpected errors or leaked credentials.
- [ ] Confirm the plugin never stores the API key in the project directory.

## Script editor features

Use a disposable GDScript file containing a small function.

- [ ] Select the function and press Help; confirm an explanation appears in chat.
- [ ] Select the function and press Summary; confirm comment lines are inserted before the selected code.
- [ ] Type a simple instruction in the prompt box, select a block, and press Action; confirm generated code is inserted after the selection.
- [ ] Use Undo to reverse each insertion.
- [ ] Confirm generated code is not executed automatically.

## Before release

- [ ] Test on the minimum Godot 4 version the project intends to support.
- [ ] Test at least one current OpenAI model available to the target API account.
- [ ] Review model/API errors and request-size behavior.
- [ ] Confirm no secrets, settings files, or real user code were committed.
- [ ] Update this checklist with the exact Godot version and test results.

This checklist is not evidence that the current branch has passed these tests. The branch has not yet been run in a Godot editor.

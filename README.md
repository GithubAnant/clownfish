# Clownfish

A tiny macOS desktop agent avatar that sits over your screen with a local-only demo chat panel.

## Run from source

```bash
swift run
```

## OpenRouter chat

Create a `.env` file in this folder:

```bash
OPENROUTER_API_KEY=your_key_here
OPENROUTER_MODEL=openrouter/owl-alpha
```

`OPENROUTER_MODEL` is optional. The app defaults to `openrouter/owl-alpha`.

## Build the app bundle

```bash
./scripts/build_app.sh
open dist/Clownfish.app
```

## Controls

- Drag the fish to move it.
- Click the fish to open or close the agent panel.
- Hover over the fish to gently magnify it.
- Use the menu-bar fish icon to resize it, reset its position, move it to another display, bring it forward, or quit.

The app runs as a menu-bar utility, so it does not create a Dock icon.
The chat panel keeps the current chat history in memory and sends it to OpenRouter.

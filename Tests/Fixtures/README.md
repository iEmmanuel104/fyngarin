# Replay fixtures

Real camera clips used as end-to-end gesture tests (`scripts/replay-tests.sh`). Record them in
**Settings ▸ Advanced ▸ Test clips**, copy them here, and add an expectations file next to each:

```json
// tap-bright.expect.json — each value is [min, max]
{ "clicks": [1, 1], "rightClicks": [0, 0], "drags": [0, 0] }
```

Suggested set (built-in camera and iPhone, each in bright / lamp / dark / backlit light):
`idle-hover` (0 clicks), `tap` (1), `double-tap` (2), `drag`, `scroll`, `long-press`, `fist-pause`, `two-hand-zoom`.
Large clips should go through Git LFS (`git lfs track "Tests/Fixtures/*.mov"`).

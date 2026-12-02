## ADR-XXX: `-scDemo camera` makes the demo project with a camera track

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Extends the debug launch arguments of
  docs/PLAN.md D.3.
- **Context:** The camera bubble and its panel can only be UI-tested on a project with a camera.
  `debug_make_demo` already takes `camera: true` (rust/sc-mobile/tests/demo.rs), but the app
  always asked for a demo without one.
- **Decision:** `-scDemo camera` (debug builds) behaves like `-scDemo 1` and passes
  `camera: true` (LaunchArguments.demoCamera, AppModel.ensureDemo). `-scDemo 1` is unchanged.
- **Alternatives:** A separate argument (`-scDemoCamera 1`); a second demo title.
- **Consequences:** Without `-scFresh 1`, an existing "Demo" project is reused whatever it has.

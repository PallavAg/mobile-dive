# Device accessibility context

Vendored from [Derrors/iphone-control, ictl-ax](https://github.com/Derrors/iphone-control/tree/d4c72219e7d0aae7b886983ad5c34e9d4fddb757/crates/ictl-ax) under the [MIT license](LICENSE).

The adapter in iOS/Native/Context.rs calls the foreground process lookup on the paired session. Only the AI that runs on the iPhone itself also reads the names and places of the controls in the app in front, when its owner names one that isn’t written on the screen and when it looks for its next step. Of a switch it also reads whether it is on. They stay on the iPhone. Our changes: `walk_names`, `switch_on`, the trait bits it needs, `attr::NAMES`, and four requests at once instead of 64. The app name resolver for a specific launch request is separate. The driver checks the foreground process immediately before dispatch.

DiveFlight.lock pins the dependencies used by Tools/prepare.sh.

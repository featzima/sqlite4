# sqlite4 example

Shows the mountains of `assets/mountains.db`. `lib/main.dart` reads them in another isolate, and finds the first climbers of a mountain
by an index.

`integration_test/` checks the package on a phone, an emulator or a simulator:

```sh
flutter test integration_test -d DEVICE
```

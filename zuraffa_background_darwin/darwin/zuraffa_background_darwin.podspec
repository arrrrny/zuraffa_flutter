Podname          = zuraffa_background_darwin
version          = 0.1.0
summary          = Darwin (iOS BGTaskScheduler / macOS NSBackgroundActivityScheduler) implementation of the zuraffa_background OS scheduler port.
description      = Places and removes OS background wakeups for the zuraffa_core background scheduler port on iOS and macOS.
homepage         = https://zuraffa.com
author           = arrrrny (https://github.com/arrrrny)
license          = { type = MIT, file = LICENSE }
source           = { git = 'https://github.com/arrrrny/zuraffa_flutter', tag = version, subpath : zuraffa_background_darwin/darwin }
platforms        = { ios = '13.0', osx = '10.15' }

dependency 'Flutter/Flutter'

swift_version = '5.0'

flutter

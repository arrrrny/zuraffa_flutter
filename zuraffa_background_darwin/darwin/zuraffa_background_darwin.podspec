Pod::Spec.new do |s|
  s.name = 'zuraffa_background_darwin'
  s.version = '8.0.0-dev.65'
  s.summary = 'Darwin (iOS BGTaskScheduler / macOS NSBackgroundActivityScheduler) implementation of the zuraffa_background OS scheduler port.'
  s.description = 'Places and removes OS background wakeups for the zuraffa_core background scheduler port on iOS and macOS.'
  s.homepage = 'https://zuraffa.com'
  s.author = 'arrrrny (https://github.com/arrrrny)'
  s.license = { type: 'MIT', file: 'LICENSE' }
  s.source = { git: 'https://github.com/arrrrny/zuraffa_flutter', tag: s.version.to_s, subpath: 'zuraffa_background_darwin/darwin' }
  s.platforms = { ios: '13.0', osx: '10.15' }

  s.source_files = 'src/**/*.swift'
  s.dependency 'Flutter/Flutter'
  s.dependency 'Flutter/Plugin'

  s.swift_version = '5.0'
end
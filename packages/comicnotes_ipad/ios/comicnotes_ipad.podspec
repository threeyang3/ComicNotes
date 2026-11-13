Pod::Spec.new do |s|
  s.name = 'comicnotes_ipad'
  s.version = '0.1.0'
  s.summary = 'Private iPad host support for ComicNotes.'
  s.description = 'System image clipboard, sharing, appearance and source-link delivery. No cloud credentials or network clients.'
  s.homepage = 'https://github.com/threeyang3/ComicNotes'
  s.license = { :type => 'Unspecified', :text => 'Project-authored private development code. See the repository distribution review before public release.' }
  s.author = { 'ComicNotes' => 'https://github.com/threeyang3/ComicNotes' }
  s.source = { :path => '.' }
  s.source_files = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.ios.deployment_target = '15.0'
  s.swift_version = '5.0'
  s.frameworks = 'UIKit', 'Photos', 'ImageIO', 'UniformTypeIdentifiers'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end

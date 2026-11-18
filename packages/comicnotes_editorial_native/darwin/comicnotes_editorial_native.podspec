Pod::Spec.new do |s|
  s.name             = 'comicnotes_editorial_native'
  s.version          = '0.1.0'
  s.summary          = 'On-demand Apple OCR, translation, WebKit EPUB reading and comic metadata editing.'
  s.description      = 'Uses Apple frameworks and system zlib. EPUB.js is a local Flutter asset; no browser engine, OCR model or third-party runtime is bundled.'
  s.homepage         = 'https://github.com/threeyang3/ComicNotes'
  s.license          = { :type => 'Proprietary', :text => 'Private project component; no separate license granted.' }
  s.author           = { 'ComicNotes contributors' => 'https://github.com/threeyang3/ComicNotes' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.swift_version    = '5.0'
  s.frameworks       = 'Vision', 'ImageIO', 'CoreGraphics', 'CryptoKit', 'PDFKit', 'WebKit'
  s.libraries        = 'z'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.resource_bundles = {
    'comicnotes_editorial_native_privacy' => ['Resources/PrivacyInfo.xcprivacy', 'Resources/MangaTag-LICENSE.txt', 'Resources/MangaTag-NOTICE.txt']
  }
end

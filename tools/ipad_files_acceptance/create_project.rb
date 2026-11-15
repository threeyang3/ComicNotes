require 'xcodeproj'

directory, swift_source = ARGV
project = Xcodeproj::Project.new(File.join(directory, 'IPadFiles.xcodeproj'))
target = project.new_target(:ui_test_bundle, 'IPadFiles', :ios, '17.0', nil, :swift)
target.build_configurations.each do |configuration|
  configuration.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.manjian.acceptance.ipad-files',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'SWIFT_VERSION' => '5.0',
    'TARGETED_DEVICE_FAMILY' => '2'
  )
end

source = project.main_group.new_file(File.absolute_path(swift_source))
target.source_build_phase.add_file_reference(source)
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target, false)
scheme.add_test_target(target)
scheme.save_as(project.path, 'IPadFiles', true)

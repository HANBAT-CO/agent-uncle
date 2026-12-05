# Run from the repository root with Ruby, the xcodeproj gem, Flutter and Xcode.
# Uses an isolated simulator and retains the XCTest result bundle at the supplied path.
require 'fileutils'
require 'open3'
require 'tmpdir'
require 'xcodeproj'

def run(*args)
  system(*args, exception: true)
end

def output(*args)
  stdout, stderr, status = Open3.capture3(*args)
  raise stderr unless status.success?
  stdout.strip
end

root = File.expand_path('../..', __dir__)
result = File.expand_path(ARGV.fetch(0))
abort "Result bundle already exists" if File.exist?(result)
runtime = ARGV.fetch(1)
device = ARGV.fetch(2, 'com.apple.CoreSimulator.SimDeviceType.iPhone-16e')
sim = output('xcrun', 'simctl', 'create', 'Task8-Photos-Verification', device, runtime)
begin
  run('xcrun', 'simctl', 'boot', sim)
  run('xcrun', 'simctl', 'bootstatus', sim, '-b')
  Dir.chdir(root) do
    run('flutter', 'build', 'ios', '--simulator', '--no-pub', '--target=integration_test/support/ios_picker_app.dart')
    run('xcrun', 'simctl', 'install', sim, 'build/ios/iphonesimulator/Runner.app')
  end
  Dir.mktmpdir('order-picker-tests') do |dir|
    Dir.chdir(dir) do
      png = File.join(root,'test/fixtures/synthetic-order.png')
      run('sips', '-s', 'format', 'heic', png, '--out', 'second.heic')
      run('xcrun', 'simctl', 'addmedia', sim, png, File.join(dir,'second.heic'))
      groups = File.expand_path("~/Library/Developer/CoreSimulator/Devices/#{sim}/data/Containers/Shared/AppGroup")
      storage = Dir.glob("#{groups}/*/.com.apple.mobile_container_manager.metadata.plist").find do |plist|
        output('/usr/libexec/PlistBuddy', '-c', 'Print :MCMMetadataIdentifier', plist) == 'group.com.apple.FileProvider.LocalStorage'
      end
      raise 'Simulator Files local storage unavailable' unless storage
      folder = File.join(File.dirname(storage), 'File Provider Storage')
      FileUtils.mkdir_p(folder)
      FileUtils.cp(File.join(root,'test/fixtures/synthetic-order.xlsx'),File.join(folder,'picker-workbook.xlsx'))

      project = Xcodeproj::Project.new('PickerVerification.xcodeproj')
      host = project.new_target(:application, 'Host', :ios, '16.1')
      tests = project.new_target(:ui_test_bundle, 'PickerUITests', :ios, '16.1')
      File.write('Host.swift', "import UIKit\n@main class Host: UIResponder, UIApplicationDelegate {}\n")
      FileUtils.cp(File.join(__dir__,'OrderPickerUITests.swift'), 'PickerUITests.swift')
      [[host,'Host.swift'],[tests,'PickerUITests.swift']].each do |target, file|
        target.add_file_references([project.main_group.new_file(file)])
        target.build_configurations.each do |config|
          config.build_settings.merge!('GENERATE_INFOPLIST_FILE'=>'YES','PRODUCT_BUNDLE_IDENTIFIER'=>"local.task8.#{target.name}",
            'SWIFT_VERSION'=>'5.0','TARGETED_DEVICE_FAMILY'=>'1','CODE_SIGNING_ALLOWED'=>'NO')
        end
      end
      tests.add_dependency(host)
      tests.build_configurations.each { |c| c.build_settings['TEST_TARGET_NAME']='Host' }
      project.save
      scheme = Xcodeproj::XCScheme.new
      scheme.add_build_target(host)
      scheme.add_test_target(tests)
      scheme.save_as(project.path, 'PickerVerification', true)
      run('xcodebuild', '-project', project.path.to_s, '-scheme', 'PickerVerification',
          '-destination', "platform=iOS Simulator,id=#{sim}", '-parallel-testing-enabled','NO',
          '-derivedDataPath', File.join(dir,'Derived'), '-resultBundlePath', result, 'test')
    end
  end
ensure
  system('xcrun','simctl','shutdown',sim)
  system('xcrun','simctl','delete',sim)
end

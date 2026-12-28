platform :ios, '17.0'
use_frameworks!

target 'EVP' do
  # MobileVLCKit (libVLC) by VideoLAN — LGPL-2.1-or-later.
  # Official CocoaPods distribution; includes a real iOS-device (arm64)
  # slice, so the app can be sideloaded onto a real iPhone.
  pod 'MobileVLCKit', '~> 3.7.3'
end

# MobileVLCKit's podspec still declares iOS 9.0, which Xcode 27 rejects
# (supported range starts at 15.0). Raise every Pods target to match the
# app's deployment target (iOS 17.0, see project.yml).
post_install do |installer|
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
    end
  end
end

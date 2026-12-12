Pod::Spec.new do |s|
  s.name                  = 'Soft10LiveChat'
  s.version               = '0.1.0'
  s.summary               = 'Soft10 Live Chat SDK for iOS.'
  s.description           = <<-DESC
    Shows your Soft10 live chat widget full screen in a WebView and adds signed user
    identity, an unread count, events and logout. UIKit and SwiftUI.
  DESC
  s.homepage              = 'https://soft10.io'
  s.license               = { :type => 'MIT', :file => 'LICENSE' }
  s.author                = { 'Smart Soft and Services MMC' => 'support@soft10.io' }
  s.source                = { :git => 'https://github.com/Soft10-az/soft10-livechat-ios.git', :tag => s.version.to_s }

  s.platform              = :ios, '14.0'
  # Swift 5 language mode, the same as Package.swift (swift-tools-version 5.9).
  # Listing 6.0 made CocoaPods build in Swift 6 mode, where strict concurrency
  # checking rejects the shared state and the WebKit delegate signatures.
  s.swift_versions        = ['5.9', '5.10']
  s.source_files          = 'Sources/Soft10LiveChat/**/*.swift'
  s.resource_bundles      = { 'Soft10LiveChat' => ['Sources/Soft10LiveChat/Resources/PrivacyInfo.xcprivacy'] }
  s.frameworks            = 'UIKit', 'WebKit', 'Security'
  s.weak_frameworks       = 'SwiftUI', 'Combine'
end

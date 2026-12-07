# Добавляет в проект Xcode для iOS расширение LiveActivity (Live Activity и Dynamic Island
# «VPN подключён») и общий файл apple/Activity/VpnActivity.swift. Запускается один раз,
# результат (project.pbxproj) хранится в git:
#   GEM_HOME=$(ls -d /opt/homebrew/Cellar/cocoapods/*/libexec) /opt/homebrew/opt/ruby/bin/ruby tool/apple_add_live_activity.rb
# Нужен, только если каталог ios/ создан заново (после tool/apple_add_tunnel.rb ios).
require 'xcodeproj'

root = File.expand_path('..', __dir__)
project = Xcodeproj::Project.open(File.join(root, 'ios', 'Runner.xcodeproj'))
abort 'Цель LiveActivity уже есть в проекте' if project.targets.any? { |t| t.name == 'LiveActivity' }
runner = project.targets.find { |t| t.name == 'Runner' } or abort 'Нет цели Runner'
group = project.main_group.children.find { |g| g.display_name == 'Apple' } or abort 'Сначала tool/apple_add_tunnel.rb ios'

bundle_id = 'shop.autohitech.astatvpn'
shared = group.new_file('Activity/VpnActivity.swift')
widget = group.new_file('LiveActivity/AstatLiveActivity.swift')
group.new_file('LiveActivity/Info.plist')

# Live Activity с ActivityContent — iOS 16.2; кнопка «Отключить» появляется с iOS 17
target = project.new_target(:app_extension, 'LiveActivity', :ios, '16.2', nil, :swift)
target.add_file_references([shared, widget])

generated = project.files.find { |f| f.path.to_s.end_with?('Generated.xcconfig') }
target.build_configurations.each do |config|
  config.base_configuration_reference = generated
  s = config.build_settings
  s['PRODUCT_NAME'] = 'LiveActivity'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = "#{bundle_id}.activity"
  s['INFOPLIST_FILE'] = '../apple/LiveActivity/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['SWIFT_VERSION'] = '5.0'
  s['SKIP_INSTALL'] = 'YES'
  s['CURRENT_PROJECT_VERSION'] = '$(FLUTTER_BUILD_NUMBER)'
  s['MARKETING_VERSION'] = '$(FLUTTER_BUILD_NAME)'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '16.2'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
end

runner.add_file_references([shared])
runner.add_dependency(target)
embed = runner.copy_files_build_phases.find { |p| p.name == 'Embed Foundation Extensions' } or abort 'Нет шага Embed Foundation Extensions'
embed.add_file_reference(target.product_reference, true).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

project.save
puts 'Готово: цель LiveActivity добавлена в ios/Runner.xcodeproj'

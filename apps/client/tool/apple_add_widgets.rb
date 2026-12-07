# Добавляет в проекты Xcode виджеты на рабочем столе (apple/Widget):
#   iOS   — в существующее расширение LiveActivity (свой идентификатор не нужен), плюс общая папка
#           для расширения и запись состояния в приложении и туннеле;
#   macOS — новое расширение Widgets (shop.autohitech.astatvpn.widgets) и канал astat/widget в приложении.
# Запускается один раз, результат (project.pbxproj) хранится в git:
#   LANG=en_US.UTF-8 GEM_HOME=$(ls -d /opt/homebrew/Cellar/cocoapods/*/libexec) /opt/homebrew/opt/ruby/bin/ruby tool/apple_add_widgets.rb
# Нужен, только если каталоги ios/ или macos/ созданы заново (после apple_add_tunnel.rb, apple_add_live_activity.rb
# и macos_add_helper.rb).
require 'xcodeproj'

root = File.expand_path('..', __dir__)
bundle_id = 'shop.autohitech.astatvpn'
app_group = "group.#{bundle_id}"

def add_sources(target, refs)
  have = target.source_build_phase.files_references
  target.add_file_references(refs.reject { |r| have.include?(r) })
end

def file_in(group, path)
  group.files.find { |f| f.path == path } || group.new_file(path)
end

# ---------- iOS ----------
ios = Xcodeproj::Project.open(File.join(root, 'ios', 'Runner.xcodeproj'))
group = ios.main_group.children.find { |g| g.display_name == 'Apple' } or abort 'Сначала tool/apple_add_tunnel.rb ios'
runner = ios.targets.find { |t| t.name == 'Runner' } or abort 'Нет цели Runner'
tunnel = ios.targets.find { |t| t.name == 'Tunnel' } or abort 'Нет цели Tunnel'
activity = ios.targets.find { |t| t.name == 'LiveActivity' } or abort 'Сначала tool/apple_add_live_activity.rb'
ios_done = activity.source_build_phase.files_references.any? { |f| f.path.to_s.end_with?('AstatHomeWidget.swift') }
puts 'iOS: виджеты уже добавлены' if ios_done
unless ios_done

app_group_file = file_in(group, 'Shared/AppGroup.swift')
state = file_in(group, 'Widget/WidgetState.swift')
intent = file_in(group, 'Widget/WidgetIntent.swift')
widget = file_in(group, 'Widget/AstatHomeWidget.swift')
globe = file_in(group, 'Widget/WidgetGlobe.swift')
channel = file_in(group, 'Runner/WidgetChannel.swift')
file_in(group, 'LiveActivity/LiveActivity.entitlements')

add_sources(runner, [app_group_file, state, intent, channel])
add_sources(tunnel, [app_group_file, state])
add_sources(activity, [app_group_file, state, intent, widget, globe])
activity.build_configurations.each do |config|
  s = config.build_settings
  # виджеты читают состояние VPN из общей папки приложения
  s['CODE_SIGN_ENTITLEMENTS'] = '../apple/LiveActivity/LiveActivity.entitlements'
  s['ASTAT_APP_GROUP'] = app_group
end
ios.save
puts 'iOS: виджеты добавлены в расширение LiveActivity'
end

# ---------- macOS ----------
mac = Xcodeproj::Project.open(File.join(root, 'macos', 'Runner.xcodeproj'))
abort 'Цель Widgets уже есть в проекте macOS' if mac.targets.any? { |t| t.name == 'Widgets' }
mac_runner = mac.targets.find { |t| t.name == 'Runner' } or abort 'Нет цели Runner'
mac_group = mac.main_group.children.find { |g| g.display_name == 'Apple' } || mac.main_group.new_group('Apple', '../apple')
m_state = file_in(mac_group, 'Widget/WidgetState.swift')
m_widget = file_in(mac_group, 'Widget/AstatHomeWidget.swift')
m_globe = file_in(mac_group, 'Widget/WidgetGlobe.swift')
m_bundle = file_in(mac_group, 'MacWidget/MacWidgets.swift')
m_channel = file_in(mac_group, 'Runner/WidgetChannel.swift')
file_in(mac_group, 'MacWidget/Info.plist')
file_in(mac_group, 'MacWidget/Widgets.entitlements')

target = mac.new_target(:app_extension, 'Widgets', :osx, '14.0', nil, :swift)
add_sources(target, [m_state, m_widget, m_globe, m_bundle])
generated = mac.files.find { |f| f.path.to_s.end_with?('Flutter-Generated.xcconfig') }
target.build_configurations.each do |config|
  s = config.build_settings
  s['PRODUCT_NAME'] = 'Widgets'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = "#{bundle_id}.widgets"
  s['INFOPLIST_FILE'] = '../apple/MacWidget/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['CODE_SIGN_ENTITLEMENTS'] = '../apple/MacWidget/Widgets.entitlements'
  # подпись без команды разработчика, как у самого приложения
  s['CODE_SIGN_IDENTITY'] = '-'
  s['CODE_SIGN_STYLE'] = 'Manual'
  s['DEVELOPMENT_TEAM'] = ''
  s['ENABLE_HARDENED_RUNTIME'] = 'YES'
  s['SWIFT_VERSION'] = '5.0'
  s['SKIP_INSTALL'] = 'YES'
  s['MACOSX_DEPLOYMENT_TARGET'] = '14.0'
  s['CURRENT_PROJECT_VERSION'] = '$(FLUTTER_BUILD_NUMBER)'
  s['MARKETING_VERSION'] = '$(FLUTTER_BUILD_NAME)'
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/../Frameworks', '@executable_path/../../../../Frameworks']
end
target.build_configurations.each { |c| c.base_configuration_reference = generated } if generated

add_sources(mac_runner, [m_state, m_channel])
mac_runner.add_dependency(target)
embed = mac_runner.copy_files_build_phases.find { |p| p.symbol_dst_subfolder_spec == :plug_ins } ||
        mac_runner.new_copy_files_build_phase('Embed Foundation Extensions').tap { |p| p.symbol_dst_subfolder_spec = :plug_ins }
embed.add_file_reference(target.product_reference, true).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
mac.save
puts 'macOS: цель Widgets добавлена в macos/Runner.xcodeproj'

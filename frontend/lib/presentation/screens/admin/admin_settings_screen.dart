import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:excellencecoachinghub/config/app_theme.dart';
import '../../../models/platform_settings.dart';
import '../../providers/platform_settings_provider.dart';
import 'app_versions_screen.dart';

class AdminSettingsScreen extends ConsumerStatefulWidget {
  const AdminSettingsScreen({super.key});

  @override
  ConsumerState<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends ConsumerState<AdminSettingsScreen> {
  // Settings state
  bool _notificationsEnabled = true;
  bool _emailNotifications = true;
  bool _pushNotifications = false;
  String _selectedTheme = 'Light';
  bool _autoSyncEnabled = true;
  int _autoSyncInterval = 30; // minutes
  bool _isInitialized = false;

  void _initialize(PlatformSettings settings) {
    if (_isInitialized) return;
    _notificationsEnabled = settings.notifications.enabled;
    _emailNotifications = settings.notifications.email;
    _pushNotifications = settings.notifications.push;
    _selectedTheme = settings.appearance.theme;
    _autoSyncEnabled = settings.dataManagement.autoSync;
    _autoSyncInterval = settings.dataManagement.syncInterval;
    _isInitialized = true;
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(platformSettingsProvider);

    return Scaffold(
      appBar: AppBar(
        leading: context.canPop() ? IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded),
          onPressed: () => context.pop(),
          tooltip: 'Back',
        ) : null,
        title: const Text('Admin Settings'),
        backgroundColor: AppTheme.primaryGreen,
        foregroundColor: Colors.white,
      ),
      body: settingsAsync.when(
        data: (settings) {
          _initialize(settings);
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Platform Configuration',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.getTextColor(context),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Manage your admin panel preferences and platform settings',
                  style: TextStyle(
                    fontSize: 16,
                    color: AppTheme.getSecondaryTextColor(context),
                  ),
                ),
                const SizedBox(height: 30),
                
                // Notifications Section
                _buildSection(
                  title: 'Notifications',
                  icon: Icons.notifications,
                  children: [
                    _buildToggleSetting(
                      title: 'Enable Notifications',
                      subtitle: 'Receive important platform updates',
                      value: _notificationsEnabled,
                      onChanged: (value) => setState(() => _notificationsEnabled = value),
                    ),
                    const SizedBox(height: 15),
                    _buildToggleSetting(
                      title: 'Email Notifications',
                      subtitle: 'Send notifications via email',
                      value: _emailNotifications,
                      onChanged: (value) => setState(() => _emailNotifications = value),
                    ),
                    const SizedBox(height: 15),
                    _buildToggleSetting(
                      title: 'Push Notifications',
                      subtitle: 'Show push notifications on device',
                      value: _pushNotifications,
                      onChanged: (value) => setState(() => _pushNotifications = value),
                    ),
                  ],
                ),
                
                const SizedBox(height: 30),
                
                // Appearance Section
                _buildSection(
                  title: 'Appearance',
                  icon: Icons.brush,
                  children: [
                    _buildDropdownSetting(
                      title: 'Theme',
                      subtitle: 'Choose your preferred theme',
                      value: _selectedTheme,
                      items: ['Light', 'Dark', 'System'],
                      onChanged: (value) => setState(() => _selectedTheme = value!),
                    ),
                  ],
                ),
            
            const SizedBox(height: 30),
            
            // Data Management Section
            _buildSection(
              title: 'Data Management',
              icon: Icons.data_usage,
              children: [
                _buildToggleSetting(
                  title: 'Auto Sync',
                  subtitle: 'Automatically sync data with backend',
                  value: _autoSyncEnabled,
                  onChanged: (value) => setState(() => _autoSyncEnabled = value),
                ),
                const SizedBox(height: 15),
                _buildSliderSetting(
                  title: 'Sync Interval',
                  subtitle: 'Minutes between auto-sync operations',
                  value: _autoSyncInterval.toDouble(),
                  min: 5,
                  max: 120,
                  divisions: 23,
                  onChanged: (value) => setState(() => _autoSyncInterval = value.toInt()),
                ),
              ],
            ),
            
            const SizedBox(height: 30),
            
            // Platform Settings Section
            _buildSection(
              title: 'Platform Settings',
              icon: Icons.settings_applications,
              children: [
                _buildSettingTile(
                  title: 'General Settings',
                  subtitle: 'Configure platform name, description and contact info',
                  icon: Icons.info_outline,
                  onTap: () => context.push('/admin/settings/general'),
                ),
                const SizedBox(height: 15),
                _buildSettingTile(
                  title: 'App updates',
                  subtitle: 'Newest and oldest allowed app versions; tell every device about an update',
                  icon: Icons.system_update_alt,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AppVersionsScreen())),
                ),
                const SizedBox(height: 15),
                _buildSettingTile(
                  title: 'Payment Configuration',
                  subtitle: 'Configure payment gateways and methods',
                  icon: Icons.payment,
                  onTap: () => context.push('/admin/settings/payments'),
                ),
                const SizedBox(height: 15),
                _buildSettingTile(
                  title: 'User Management',
                  subtitle: 'Configure user roles and permissions',
                  icon: Icons.people,
                  onTap: () => context.push('/admin/settings/users'),
                ),
                const SizedBox(height: 15),
                _buildSettingTile(
                  title: 'Content Moderation',
                  subtitle: 'Set content review and approval policies',
                  icon: Icons.security,
                  onTap: () => context.push('/admin/settings/moderation'),
                ),
              ],
            ),
            
            const SizedBox(height: 30),
            
            // Danger Zone Section
            _buildSection(
              title: 'Danger Zone',
              icon: Icons.warning_amber,
              backgroundColor: AppTheme.getErrorColor(context).withOpacity(0.1),
              borderColor: AppTheme.getErrorColor(context).withOpacity(0.3),
              children: [
                _buildDangerTile(
                  title: 'Reset All Data',
                  subtitle: 'Permanently delete all platform data',
                  icon: Icons.delete_forever,
                  onTap: _confirmDataReset,
                ),
                const SizedBox(height: 15),
                _buildDangerTile(
                  title: 'Restore Default Settings',
                  subtitle: 'Reset all settings to factory defaults',
                  icon: Icons.restore,
                  onTap: _confirmSettingsReset,
                ),
              ],
            ),
            
            const SizedBox(height: 30),
            
            // Save Button
            Center(
              child: ElevatedButton(
                onPressed: _saveSettings,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Save Settings',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            
                const SizedBox(height: 20),
              ],
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) => Center(child: Text('Error: $err')),
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required IconData icon,
    required List<Widget> children,
    Color? backgroundColor,
    Color? borderColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: backgroundColor ?? AppTheme.getCardColor(context),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: borderColor ?? AppTheme.getBorderColor(context),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: AppTheme.getBorderColor(context).withOpacity(0.2),
            spreadRadius: 1,
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  color: AppTheme.primaryGreen,
                  size: 24,
                ),
              ),
              const SizedBox(width: 15),
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.getTextColor(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          ...children,
        ],
      ),
    );
  }

  Widget _buildToggleSetting({
    required String title,
    required String subtitle,
    required bool value,
    required Function(bool) onChanged,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.getTextColor(context),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 14,
                  color: AppTheme.getSecondaryTextColor(context),
                ),
              ),
            ],
          ),
        ),
        Switch(
          value: value,
          onChanged: onChanged,
          activeThumbColor: AppTheme.primaryGreen,
        ),
      ],
    );
  }

  Widget _buildDropdownSetting({
    required String title,
    required String subtitle,
    required String value,
    required List<String> items,
    required Function(String?) onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.getTextColor(context),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 14,
            color: AppTheme.getSecondaryTextColor(context),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(
            color: AppTheme.getCardColor(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.getBorderColor(context)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              icon: const Icon(Icons.arrow_drop_down),
              items: items.map((String item) {
                return DropdownMenuItem<String>(
                  value: item,
                  child: Text(item),
                );
              }).toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSliderSetting({
    required String title,
    required String subtitle,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required Function(double) onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.getTextColor(context),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 14,
            color: AppTheme.getSecondaryTextColor(context),
          ),
        ),
        const SizedBox(height: 15),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: value,
                min: min,
                max: max,
                divisions: divisions,
                activeColor: AppTheme.primaryGreen,
                inactiveColor: AppTheme.getBorderColor(context),
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 15),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.primaryGreen.withOpacity(0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '${value.toInt()} min',
                style: TextStyle(
                  color: AppTheme.primaryGreen,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSettingTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Function() onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: AppTheme.getSurfaceColor(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.getBorderColor(context)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.accent.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                color: AppTheme.accent,
                size: 24,
              ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.getTextColor(context),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 14,
            color: AppTheme.getSecondaryTextColor(context),
          ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios,
              size: 16,
              color: AppTheme.getSecondaryTextColor(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDangerTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Function() onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: AppTheme.getErrorColor(context).withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.getErrorColor(context).withOpacity(0.3)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                color: AppTheme.getErrorColor(context),
                size: 24,
              ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.getErrorColor(context),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 14,
                      color: AppTheme.getErrorColor(context),
                    ),
                  ),
                ],
              ),
            ),
              Icon(
                Icons.arrow_forward_ios,
                size: 16,
                color: AppTheme.getErrorColor(context),
              ),
          ],
        ),
      ),
    );
  }

  void _saveSettings() async {
    final notifier = ref.read(platformSettingsProvider.notifier);
    
    final newNotifications = NotificationSettings(
      enabled: _notificationsEnabled,
      email: _emailNotifications,
      push: _pushNotifications,
    );
    
    final newAppearance = AppearanceSettings(theme: _selectedTheme);
    
    final newDataManagement = DataManagementSettings(
      autoSync: _autoSyncEnabled,
      syncInterval: _autoSyncInterval,
    );
    
    final successNotifications = await notifier.updateNotificationSettings(newNotifications);
    final successAppearance = await notifier.updateAppearanceSettings(newAppearance);
    final successData = await notifier.updateDataManagementSettings(newDataManagement);
    
    final success = successNotifications && successAppearance && successData;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success ? 'Settings saved successfully' : 'Failed to save some settings'),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
  }

  void _confirmDataReset() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Reset All Data'),
          content: const Text(
            'Are you sure you want to reset all data? This action cannot be undone and will permanently delete all courses, students, payments, and platform data.',
            style: TextStyle(fontSize: 16),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                // TODO: Implement data reset
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Data reset functionality coming soon'),
                    backgroundColor: Colors.orange,
                  ),
                );
              },
              child: const Text(
                'RESET DATA',
                style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }

  void _confirmSettingsReset() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Restore Default Settings'),
          content: const Text(
            'Are you sure you want to restore all settings to their default values?',
            style: TextStyle(fontSize: 16),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                // Reset all settings to defaults
                setState(() {
                  _notificationsEnabled = true;
                  _emailNotifications = true;
                  _pushNotifications = false;
                  _selectedTheme = 'Light';
                  _autoSyncEnabled = true;
                  _autoSyncInterval = 30;
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Settings restored to defaults'),
                    backgroundColor: Colors.green,
                  ),
                );
              },
              child: const Text(
                'RESTORE',
                style: TextStyle(color: AppTheme.primaryGreen, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }
}
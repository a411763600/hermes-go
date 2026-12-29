import 'package:material_ui/material_ui.dart';

import 'certificate.dart';

/// Visual comparison and file import both refer to the same public leaf.
/// No editable fields here. The password belongs only on the login screen.
class CertificatePanel extends StatelessWidget {
  const CertificatePanel({
    super.key,
    required this.endpoint,
    required this.fingerprint,
    required this.validUntil,
    required this.changed,
    required this.busy,
    required this.error,
    required this.onConfirm,
    required this.onImport,
  });

  final Uri endpoint;
  final String fingerprint;
  final DateTime validUntil;
  final bool changed;
  final bool busy;
  final String? error;
  final VoidCallback onConfirm;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final date = validUntil.toLocal().toString().split(' ').first;
    // Four fixed rows of eight bytes make comparing the whole digest easier.
    final rows = RegExp('.{16}')
        .allMatches(fingerprint)
        .map((part) => formatFingerprint(part[0]!))
        .join('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (changed) ...[
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: colors.error, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '服务器证书已更换',
                  style: TextStyle(
                    color: colors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
        Text(
          changed
              ? '如果你没有更换证书，请返回并联系管理员。请与管理端核对新指纹，完全一致后再继续。'
              : '系统无法确认这张证书的来源。请与服务器管理端核对下方指纹，完全一致后再继续。',
          style: TextStyle(height: 1.5, color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 19,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        endpoint.authority,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '有效期至 $date',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const Divider(height: 22),
                Text(
                  'SHA-256 指纹',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  rows,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 15,
                    height: 1.45,
                    letterSpacing: 0.35,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '仅信任此地址和端口。下次连接时自动核对。',
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: colors.onSurfaceVariant,
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              error!,
              style: TextStyle(height: 1.5, color: colors.error),
            ),
          ),
        const SizedBox(height: 16),
        if (busy) const LinearProgressIndicator(minHeight: 2),
        FilledButton(
          onPressed: busy ? null : onConfirm,
          style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
          child: Text(
            changed ? '信任新证书并继续' : '信任此证书并继续',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: busy ? null : onImport,
          icon: const Icon(Icons.file_open_outlined, size: 18),
          label: const Text('从文件导入证书'),
        ),
      ],
    );
  }
}

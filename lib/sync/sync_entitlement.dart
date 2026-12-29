/// 将来的な有料会員・権限管理を見据えたアカウント区分。
///
/// 現時点（個人利用・Spark プラン）では既定でクラウド同期を許可する。
/// 課金・広告・決済UI・回数制限は実装しない。
enum AccountTier {
  free('free', '無料アカウント'),
  plus('plus', 'プラス会員'),
  developer('developer', '開発者');

  const AccountTier(this.id, this.labelJa);

  final String id;
  final String labelJa;

  static AccountTier fromId(String? raw) {
    for (final t in AccountTier.values) {
      if (t.id == raw) {
        return t;
      }
    }
    return AccountTier.free;
  }
}

/// サーバー側（Firestore `meta/profile.entitlement`）から読み取る同期権限情報。
/// クライアント側からの書き換えは Security Rules で禁止する。
class SyncEntitlement {
  const SyncEntitlement({
    required this.tier,
    required this.cloudSyncAllowed,
    this.reasonJa,
  });

  /// 現時点の個人利用モード用既定権限（全ログインユーザーで同期許可）。
  static const SyncEntitlement personalDefault = SyncEntitlement(
    tier: AccountTier.free,
    cloudSyncAllowed: true,
  );

  final AccountTier tier;
  final bool cloudSyncAllowed;
  final String? reasonJa;

  factory SyncEntitlement.fromMap(Map<String, dynamic>? map) {
    if (map == null) {
      return personalDefault;
    }
    final tier = AccountTier.fromId(map['tier'] as String?);
    final allowed = map['cloudSyncAllowed'];
    if (allowed is bool) {
      return SyncEntitlement(
        tier: tier,
        cloudSyncAllowed: allowed,
        reasonJa: map['reasonJa'] as String?,
      );
    }
    return SyncEntitlement(
      tier: tier,
      cloudSyncAllowed: true,
    );
  }

  Map<String, dynamic> toMap() => {
        'tier': tier.id,
        'cloudSyncAllowed': cloudSyncAllowed,
        if (reasonJa != null) 'reasonJa': reasonJa,
      };
}

/// 認証・同期ロジックから権限判定を分離するサービス。
class SyncEntitlementService {
  const SyncEntitlementService({this.allowPersonalFreeSync = true});

  final bool allowPersonalFreeSync;

  /// 現在の権限情報に基づいてクラウド同期を利用できるか判定する。
  SyncEntitlement resolve(Map<String, dynamic>? serverEntitlementMap) {
    if (serverEntitlementMap == null) {
      return SyncEntitlement(
        tier: AccountTier.free,
        cloudSyncAllowed: allowPersonalFreeSync,
        reasonJa: allowPersonalFreeSync ? null : 'このアカウントではクラウド同期が無効です',
      );
    }
    return SyncEntitlement.fromMap(serverEntitlementMap);
  }

  bool canUseCloudSync(SyncEntitlement entitlement) =>
      entitlement.cloudSyncAllowed;
}

/// Human initiator of an AI-assisted action (INV-ASSIST-1).
final class HumanInitiator {
  HumanInitiator({
    required this.userId,
    required Set<String> permissions,
  }) : permissions = Set.unmodifiable(permissions);

  final String userId;
  final Set<String> permissions;

  bool hasPermission(String required) => permissions.contains(required);
}

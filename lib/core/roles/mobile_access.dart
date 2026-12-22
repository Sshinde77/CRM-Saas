import 'app_role.dart';
import '../../models/auth_models.dart';

bool verifiedOwner(AuthMeResponse? profile) =>
    profile?.fullAccess == true &&
    AppRole.fromRaw(profile?.user?.role) == AppRole.admin;

bool acceptsMobileProfile(String? loginRole, AuthMeResponse? profile) {
  final initial = AppRole.fromRaw(loginRole);
  final current = AppRole.fromRaw(profile?.user?.role);
  if (initial == AppRole.superAdmin || current == AppRole.superAdmin)
    return false;
  if (initial == AppRole.admin || current == AppRole.admin) {
    return verifiedOwner(profile) &&
        (initial == AppRole.admin || initial == AppRole.unknown);
  }
  return true;
}

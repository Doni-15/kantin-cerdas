enum AuthFailure implements Exception {
  invalidCredentials,
  invalidSession,
  emailNotVerified,
  inactiveAccount,
  profileIncomplete,
  providerManaged,
  googleDisabled,
  signupEmailInvalid,
  signupEmailDeliveryRestricted,
  invalidInput,
  invalidCode,
  weakPassword,
  samePassword,
  emailUnavailable,
  rateLimited,
  unavailable,
}

/// Menyimpan alasan penonaktifan opsional yang aman ditampilkan untuk [AuthFailure.inactiveAccount].
class InactiveAccountAuthException implements Exception {
  const InactiveAccountAuthException({this.reason});

  final String? reason;
}

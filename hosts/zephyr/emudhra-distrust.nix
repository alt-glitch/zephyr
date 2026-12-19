# eMudhra intermediate-CA compromise (2026-10-20, https://emudhra.we-have-a-problem.com/).
# Patched NSS (3.131.1) drops these two roots; this does the same on 3.126 until nixos-unstable
# catches up. Matches upstream, so it is safe to leave in place after the cacert bump.
{
  security.pki.caCertificateBlacklist = [
    "Comodo AAA Services root"
    "emSign ECC Root CA - G3"
  ];
}

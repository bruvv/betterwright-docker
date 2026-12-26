#!/usr/bin/env bash
set -euo pipefail
mkdir -p .generated/trivy
curl --fail --silent --show-error --location --retry 3 \
    https://github.com/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-64bit.tar.gz -o .generated/trivy/trivy.tgz
echo 'c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6  .generated/trivy/trivy.tgz' | sha256sum -c -
tar -xzf .generated/trivy/trivy.tgz -C .generated/trivy trivy
.generated/trivy/trivy image --scanners vuln --timeout 15m --format json --output .generated/vulnerabilities.json "$1"
jq -e '.Results | type == "array" and length > 0' .generated/vulnerabilities.json >/dev/null
jq -r '[.Results[]?.Vulnerabilities[]?] | group_by(.Severity) | .[] | "\(.[0].Severity): \(length)"' .generated/vulnerabilities.json
# Gate known fixable HIGH and CRITICAL CVEs; disclose the details in output.
jq -r '.Results[]?.Vulnerabilities[]? | select((.Severity=="HIGH" or .Severity=="CRITICAL") and ((.FixedVersion // "") != "")) | [.VulnerabilityID,.PkgName,.InstalledVersion,.FixedVersion,.Severity] | @tsv' .generated/vulnerabilities.json
jq -e '[.Results[]?.Vulnerabilities[]? | select((.Severity=="HIGH" or .Severity=="CRITICAL") and ((.FixedVersion // "") != ""))] | length == 0' .generated/vulnerabilities.json

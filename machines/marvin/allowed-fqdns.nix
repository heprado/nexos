# Exact names allowed by the default-deny egress policy. Add new ones as the
# pcaps show what is needed. DeepSeek endpoints are kept so the harness stays
# reachable; GitHub's asset/raw hosts are included so the site actually loads.
[
  "github.com"
  "www.github.com"
  "api.github.com"
  "alive.github.com"
  "gist.github.com"
  "docs.github.com"
  "raw.githubusercontent.com"
  "gist.githubusercontent.com"
  "objects.githubusercontent.com"
  "avatars.githubusercontent.com"
  "user-images.githubusercontent.com"
  "camo.githubusercontent.com"
  "github.githubassets.com"
  "deepseek.com"
  "www.deepseek.com"
  "api.deepseek.com"
  "harness.deepseek.com"
  "platform.deepseek.com"
  "chat.deepseek.com"
  "cdn.deepseek.com"
]

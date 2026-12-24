#!/bin/sh -e

# Installs everything the GitHub instrumentations need on the runner.
# This includes some common tools and the package itself, either the one that belongs to the version of the action,
# or a custom one. If one way to get the package fails, it falls back to another.

export GITHUB_ACTION_REPOSITORY="${GITHUB_ACTION_REPOSITORY:-"$GITHUB_REPOSITORY"}"

ensure_installed() { for item in "$@"; do type "${item%%;*}" 1>/dev/null 2>/dev/null || echo "${item#*;}"; done | sort -u | xargs -r sudo apt-get -o Dpkg::Options::=--force-unsafe-io -y install; }
ensure_installed jq curl wget "$@" || (sudo apt-get update && ensure_installed jq curl wget "$@")

install_deb() { sudo -E -H apt-get -o Dpkg::Options::=--force-unsafe-io "$@" || { sudo apt-get update && sudo -E -H apt-get -o Dpkg::Options::=--force-unsafe-io "$@"; }; } # runners are ephemeral, dpkg does not need to fsync every unpacked file

if ! type otel.sh 2>/dev/null; then
  echo "::debug::Installing ..."
  action_tag_name="${GITHUB_ACTION_REF#*@}"
  version="$(cat ../../../VERSION)"
  arch="$(arch | sed s/x86_64/amd64/g | sed s/aarch64/arm64/g | sed 's/le$/el/g')"
  if [ "$GITHUB_REPOSITORY" = "$GITHUB_ACTION_REPOSITORY" ] && [ -f "$GITHUB_WORKSPACE"/opentelemetry-shell_"$version"_"$arch".deb ]; then
    echo "::debug::Installing local debian ..."
    install_deb install -y "$GITHUB_WORKSPACE"/opentelemetry-shell_"$version"_"$arch".deb || exit 1
  elif [ -n "${OTEL_GITHUB_INSTALL_PACKAGE_URL:-}" ]; then
    echo "::debug::Downloading debian from the configured URL and installing ..."
    debian_file=/var/cache/apt/archives/opentelemetry-shell_"$version"_"$arch".deb
    package_file="$(mktemp)"
    wget -q -O "$package_file" "$OTEL_GITHUB_INSTALL_PACKAGE_URL" || exit 1
    sudo mv "$package_file" "$debian_file"
    install_deb -o Binary::apt::APT::Keep-Downloaded-Packages=true install -y "$debian_file" || exit 1
  else
    echo "::debug::Downloading debian and installing ..."
    debian_file=/var/cache/opentelemetry_shell/packages/opentelemetry-shell_"$version"_"$arch".deb
    sudo mkdir -p /var/cache/opentelemetry_shell/packages
    [ "$action_tag_name" = main ] || action_tag_name=v"$version"
    GITHUB_REPOSITORY="$GITHUB_ACTION_REPOSITORY" gh_release "$action_tag_name" | jq '.assets[] | select(.name | endswith("_'"$arch"'.deb")) | .url' -r | xargs -0 -I '{}' wget --header "Authorization: Bearer $INPUT_GITHUB_TOKEN" --header 'Accept: application/octet-stream' -O - '{}' | sudo tee "$debian_file" >/dev/null
    install_deb -o Binary::apt::APT::Keep-Downloaded-Packages=true install -y "$debian_file"
  fi || (
    echo ::warning::'Cannot find release for specified tag, falling back to latest. This may be due to tags that haven'\''t finished building yet (like in a fresh fork), in which case this will resolve automatically.' >&2
    curl --fail -L -s -H "Authorization: Bearer $INPUT_GITHUB_TOKEN" "${GITHUB_API_URL:-https://api.github.com}"/repos/"$GITHUB_ACTION_REPOSITORY"/releases/latest | jq '.assets[] | select(.name | endswith("_all.deb")) | .url' -r | head -n 1 | xargs -0 -I '{}' wget --header "Authorization: Bearer $INPUT_GITHUB_TOKEN" --header 'Accept: application/octet-stream' -O /tmp/package.deb '{}'
    install_deb install -y /tmp/package.deb
  ) || (echo ::warning::'Cannot find any release in repository, falling back to root repository' >&2 && wget -O - https://raw.githubusercontent.com/plengauer/Thoth/main/INSTALL.sh | sh -e)
fi

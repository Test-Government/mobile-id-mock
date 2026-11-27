#!/bin/sh
# The one switch between "the pipeline is complete" and "the pipeline publishes".
#
# OK_FLOW=0: the test PKI cannot issue Mobile-ID certificates, so nothing can show that an `OK`
#            flow of the deployed mock works, or that its certificates chain to the PKI, pass
#            OCSP and have DEMO's profile. scripts/e2e.sh leaves those checks out, and
#            scripts/publish.sh publishes NOTHING: by the rule of this mock, no image and no
#            chart leaves the repository without that proof.
# OK_FLOW=1: scripts/e2e.sh runs those checks on every pull request and every push, and they
#            cannot be switched off from outside; scripts/publish.sh publishes.
#
# So publishing opens by the same commit that makes the certificate checks part of the gate,
# and only if that commit's own e2e run passes with them. Set it to 1 in a pull request,
# together with a test PKI image in e2e/test-pki.yaml and docker-compose.yml that has the
# Mobile-ID issuer. README, "Publishing is closed", has the whole list.
#
# Sourced by scripts/e2e.sh and scripts/publish.sh. It is not read from the environment.
# shellcheck disable=SC2034 # read by the scripts that source this file
OK_FLOW=0

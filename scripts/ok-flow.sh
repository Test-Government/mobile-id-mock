#!/bin/sh
# The one switch between "the pipeline publishes" and "the pipeline is complete and publishes
# nothing".
#
# OK_FLOW=1: scripts/e2e.sh runs the `OK` flows of the deployed mock and the checks of the
#            certificate behind them (its chain to the PKI's root, OCSP, DEMO's profile) on
#            every pull request and every push, and they cannot be switched off from outside;
#            scripts/publish.sh publishes. The test PKI of e2e/test-pki.yaml and
#            docker-compose.yml has to have the Mobile-ID issuer the mock asks for (PKI_CA):
#            with an image that lacks it the mock answers 500 where a certificate is needed,
#            and the e2e run fails at the first `OK` flow.
# OK_FLOW=0: scripts/e2e.sh leaves those checks out, and scripts/publish.sh publishes NOTHING:
#            by the rule of this mock, no image and no chart leaves the repository without
#            that proof. The setting for a time in which no test PKI issues Mobile-ID
#            certificates.
#
# So the checks of the certificate and publishing are switched by the same line, in a pull
# request whose own e2e run has to pass with it. README, "Nothing is published yet", has what
# else stands before a candidate.
#
# Sourced by scripts/e2e.sh and scripts/publish.sh. It is not read from the environment.
# shellcheck disable=SC2034 # read by the scripts that source this file
OK_FLOW=1

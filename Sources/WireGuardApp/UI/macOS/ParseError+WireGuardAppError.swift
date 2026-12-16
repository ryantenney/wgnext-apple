// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import Cocoa

// We have this in a separate file because we don't want the network extension
// code to see WireGuardAppError and tr(). Also, this extension is used only on macOS.

extension TunnelConfiguration.ParseError: WireGuardAppError {
    var alertText: AlertText {
        switch self {
        case .invalidLine(let line):
            return (tr(format: "macAlertInvalidLine (%@)", String(line)), "")
        case .noInterface:
            return (tr("macAlertNoInterface"), "")
        case .multipleInterfaces:
            return (tr("macAlertMultipleInterfaces"), "")
        case .interfaceHasNoPrivateKey:
            return (tr("alertInvalidInterfaceMessagePrivateKeyRequired"), tr("alertInvalidInterfaceMessagePrivateKeyInvalid"))
        case .interfaceHasInvalidPrivateKey:
            return (tr("macAlertPrivateKeyInvalid"), tr("alertInvalidInterfaceMessagePrivateKeyInvalid"))
        case .interfaceHasInvalidListenPort(let value):
            return (tr(format: "macAlertListenPortInvalid (%@)", value), tr("alertInvalidInterfaceMessageListenPortInvalid"))
        case .interfaceHasInvalidAddress(let value):
            return (tr(format: "macAlertAddressInvalid (%@)", value), tr("alertInvalidInterfaceMessageAddressInvalid"))
        case .interfaceHasInvalidDNS(let value):
            return (tr(format: "macAlertDNSInvalid (%@)", value), tr("alertInvalidInterfaceMessageDNSInvalid"))
        case .interfaceHasInvalidMTU(let value):
            return (tr(format: "macAlertMTUInvalid (%@)", value), tr("alertInvalidInterfaceMessageMTUInvalid"))
        case .interfaceHasInvalidExcludedIP(let value):
            return (tr(format: "macAlertExcludedIPInvalid (%@)", value), tr("alertInvalidInterfaceMessageExcludedIPsInvalid"))
        case .interfaceHasInvalidExcludeLocalNetwork(let value):
            return (tr(format: "macAlertExcludeLocalNetworkInvalid (%@)", value), tr("alertInvalidInterfaceMessageExcludeLocalNetworkInvalid"))
        case .interfaceHasUnrecognizedKey(let value):
            return (tr(format: "macAlertUnrecognizedInterfaceKey (%@)", value), tr("macAlertInfoUnrecognizedInterfaceKey"))
        case .peerHasNoPublicKey:
            return (tr("alertInvalidPeerMessagePublicKeyRequired"), tr("alertInvalidPeerMessagePublicKeyInvalid"))
        case .peerHasInvalidPublicKey:
            return (tr("macAlertPublicKeyInvalid"), tr("alertInvalidPeerMessagePublicKeyInvalid"))
        case .peerHasInvalidPreSharedKey:
            return (tr("macAlertPreSharedKeyInvalid"), tr("alertInvalidPeerMessagePreSharedKeyInvalid"))
        case .peerHasInvalidAllowedIP(let value):
            return (tr(format: "macAlertAllowedIPInvalid (%@)", value), tr("alertInvalidPeerMessageAllowedIPsInvalid"))
        case .peerHasInvalidEndpoint(let value):
            return (tr(format: "macAlertEndpointInvalid (%@)", value), tr("alertInvalidPeerMessageEndpointInvalid"))
        case .peerHasInvalidPersistentKeepAlive(let value):
            return (tr(format: "macAlertPersistentKeepliveInvalid (%@)", value), tr("alertInvalidPeerMessagePersistentKeepaliveInvalid"))
        case .peerHasUnrecognizedKey(let value):
            return (tr(format: "macAlertUnrecognizedPeerKey (%@)", value), tr("macAlertInfoUnrecognizedPeerKey"))
        case .peerHasInvalidTransferBytes(let line):
            return (tr(format: "macAlertInvalidLine (%@)", String(line)), "")
        case .peerHasInvalidLastHandshakeTime(let line):
            return (tr(format: "macAlertInvalidLine (%@)", String(line)), "")
        case .multiplePeersWithSamePublicKey:
            return (tr("alertInvalidPeerMessagePublicKeyDuplicated"), "")
        case .multipleEntriesForKey(let value):
            return (tr(format: "macAlertMultipleEntriesForKey (%@)", value), "")
        case .onDemandRuleInvalid(let index, let error):
            return (tr(format: "macAlertOnDemandRuleInvalid (%d)", index + 1), error.localizedMessage)
        }
    }
}

extension OnDemandRule.ParseError {
    var localizedMessage: String {
        switch self {
        case .noAction:
            return tr("onDemandParseErrorNoAction")
        case .invalidAction(let value):
            return tr(format: "onDemandParseErrorInvalidAction (%@)", value)
        case .invalidInterface(let value):
            return tr(format: "onDemandParseErrorInvalidInterface (%@)", value)
        case .invalidDNSServer(let value):
            return tr(format: "onDemandParseErrorInvalidDNSServer (%@)", value)
        case .invalidProbeURL(let value):
            return tr(format: "onDemandParseErrorInvalidProbeURL (%@)", value)
        case .invalidValue(let key, let value):
            return tr(format: "onDemandParseErrorInvalidValue (%1$@ %2$@)", key, value)
        case .unterminatedQuote(let value):
            return tr(format: "onDemandParseErrorUnterminatedQuote (%@)", value)
        case .domainKeyWithoutEvaluateConnection(let key):
            return tr(format: "onDemandParseErrorDomainKeyWithoutEvaluate (%@)", key)
        case .evaluateConnectionWithoutDomains:
            return tr("onDemandParseErrorEvaluateWithoutDomains")
        case .domainOptionWithoutConnectDomains(let key):
            return tr(format: "onDemandParseErrorDomainOptionWithoutConnectDomains (%@)", key)
        case .unrecognizedKey(let key):
            return tr(format: "onDemandParseErrorUnrecognizedKey (%@)", key)
        }
    }
}

/// Errors in a group's advanced rules text (only `[OnDemand]` sections).
extension OnDemandRule.SectionsParseError: WireGuardAppError {
    var alertText: AlertText {
        switch self {
        case .invalidLine(let line):
            return (tr(format: "macAlertInvalidLine (%@)", line), tr("macGroupOnDemandRulesOnlySections"))
        case .unexpectedSection(let header):
            return (tr(format: "macAlertGroupOnDemandUnexpectedSection (%@)", header), tr("macGroupOnDemandRulesOnlySections"))
        case .multipleEntriesForKey(let key):
            return (tr(format: "macAlertMultipleEntriesForKey (%@)", key), "")
        case .invalidRule(let index, let error):
            return (tr(format: "macAlertOnDemandRuleInvalid (%d)", index + 1), error.localizedMessage)
        }
    }
}

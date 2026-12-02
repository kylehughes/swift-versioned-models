# ``VersionedModels``

Migrate Swift models across schema versions in memory and decode versioned `Codable` payloads forward to your current model type.

## Overview

`VersionedModels` separates versioned model migration into two layers:

- **Format-agnostic migration:** ``ModelVersion`` and ``Versionable`` link each schema version to its immediate predecessor in memory with no `Codable` requirement.
- **Additive `Codable` persistence:** ``DecodableVersionable``, ``VersionedPayload``, and ``VersionedPayloadFormat`` validate the raw version before reading the model payload and upgrade older stored data step-by-step to your destination type—using the built-in ``VersionedEnvelope``, ``FlattenedVersionedPayload``, or ``UnkeyedVersionedPayload`` shapes, or your own custom wire format.

## Topics

### Versioned Migration Core

- ``ModelVersion``
- ``Versionable``
- ``MigrationChainValidationScope``

### Codable Persistence

- ``DecodableVersionable``
- ``CodableVersionable``
- ``VersionedPayload``
- ``VersionedEnvelope``
- ``FlattenedVersionedPayload``
- ``UnkeyedVersionedPayload``

### Payload Formats

- ``VersionedPayloadFormat``
- ``KeyedVersionedPayloadFormat``
- ``FlattenedVersionedPayloadFormat``
- ``VersionedPayloadFormats``
- ``VersionedModelDecoder``

### Errors

- ``VersionedPayloadDecodingError``
- ``VersionMigrationError``

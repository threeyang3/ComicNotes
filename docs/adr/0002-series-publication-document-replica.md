# Series, Publication, Document, Replica

## Context

A publication can have multiple readable files and a file can have multiple
storage locations. A path cannot be the identity of a work or a page.

## Decision

Series is the logical work. Publication is an ordered editorial unit. Document
is a readable format and page map. DocumentReplica is a location and
availability record for one Document.

## Consequences

Downloads add replicas, so progress and annotations survive storage changes.
The current compatibility fields on Publication are deprecated and will be
removed after all composition code uses the new repositories.

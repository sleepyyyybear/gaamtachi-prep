---
sessionId: session-261206-202803-1vss
---

# Requirements

### Overview & Goals
Remove the non-responsive `Feed`, `Play`, and `Cuddle` items from the standard Pet Room so the UI no longer presents them as care actions.

### Scope
- Remove only those three rows from `PetRoomScreen`.
- Keep `Dress up`, other Pet Room navigation, and the separate working `Feed`/`Play` controls in `WPetOnlyRoom` unchanged.

# Technical Design

### Current Implementation
`PetRoomScreen` in `flutter/lib/ui/screens/bong.dart` renders `Feed`, `Play`, and `Cuddle` with `WRow` but supplies neither `to` nor `act`. In `flutter/lib/ui/kit.dart`, `WRow` sets `ListTile.onTap` only when one of those callbacks is supplied, so these rows are inert. By contrast, `WPetOnlyRoom` provides callbacks for its `Feed` and `Play` buttons; `flutter/test/pet_only_test.dart` verifies the Feed response.

### Proposed Changes
Remove the three inert `WRow` entries from `PetRoomScreen`. Preserve the existing `Dress up` button and all other room content; do not alter the pet-only room actions because they are functional and separately tested.

# Testing

### Validation Approach
Update the Pet Room scenario in `flutter/integration_test/app_e2e_test.dart` to expect the three labels to be absent instead of attempting to tap them. Retain the check that `Dress up` opens the shop, and run the relevant Flutter tests, including `flutter/test/pet_only_test.dart`, to ensure the separate pet-only actions still work.

# Delivery Steps

### ✓ Step 1: Remove inert care rows from PetRoomScreen
The standard Pet Room no longer displays `Feed`, `Play`, or `Cuddle` as unresponsive items.
- In `flutter/lib/ui/screens/bong.dart`, remove the three `WRow` entries from `PetRoomScreen`.
- Preserve the surrounding room content, including the feature card and `Dress up` navigation.
- Leave the callback-backed actions in `WPetOnlyRoom` unchanged.

### ✓ Step 2: Align Pet Room integration coverage
The integration test verifies the care rows are absent and continues to cover the existing shop navigation.
- In `flutter/integration_test/app_e2e_test.dart`, update the Pet Room & Wardrobe scenario to assert `Feed`, `Play`, and `Cuddle` are not shown rather than tapping them.
- Keep the `Dress up` to Shop assertion and wardrobe checks.
- Run the relevant Flutter tests, including `flutter/test/pet_only_test.dart`, to confirm pet-only actions remain functional.
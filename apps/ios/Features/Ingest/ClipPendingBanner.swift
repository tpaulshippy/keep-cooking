// Keep Cooking — Share Handoff
// apps/ios/Features/Ingest/ClipPendingBanner.swift
//
// In-app banner shown on next app open when a share-extension clip is
// waiting. The shell feeds it; this view holds no business logic.

import SwiftUI

public struct ClipPendingBanner: View {
    var onReview: () -> Void
    var onLater: () -> Void

    public init(onReview: @escaping () -> Void, onLater: @escaping () -> Void) {
        self.onReview = onReview
        self.onLater = onLater
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "link.badge.plus")
                .font(.title2)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("New clip waiting")
                    .font(.subheadline.bold())
                Text("Review it to save the recipe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(spacing: 4) {
                Button("Review", action: onReview)
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .accessibilityIdentifier("ClipPendingReviewButton")
                Button("Later", action: onLater)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("ClipPendingBanner")
        .accessibilityElement(children: .contain)
    }
}

//
//  FriendSexFilterTests.swift
//  MaraudersTests
//

import Testing

@testable import Marauders

/// The Map's filter over the pins the Worker sent: All keeps everyone, a sex keeps only the friends who picked it, and
/// a friend who has not picked one is under All and under no other choice.
@MainActor
struct FriendSexFilterTests {
    private func friend(_ handle: String, _ sex: ProfileSex?) -> FriendLocation {
        FriendLocation(handle: handle, avatarURL: nil, latitude: 13.77, longitude: 100.52, updatedAt: nil, sex: sex)
    }

    /// One friend of each sex and one with none, in this order.
    private var everyone: [FriendLocation] {
        [friend("@m", .male), friend("@f", .female), friend("@o", .other), friend("@n", nil)]
    }

    private func handles(_ filter: ProfileSex?, of friends: [FriendLocation]) -> [String] {
        FriendSexFilter.friends(friends, matching: filter).map(\.handle)
    }

    @Test func allKeepsEveryFriendEvenOneWithNoSex() {
        #expect(handles(nil, of: everyone) == ["@m", "@f", "@o", "@n"])
    }

    @Test func aSexKeepsOnlyTheFriendsWhoPickedIt() {
        #expect(handles(.male, of: everyone) == ["@m"])
        #expect(handles(.female, of: everyone) == ["@f"])
        #expect(handles(.other, of: everyone) == ["@o"])
    }

    @Test func aFriendWithNoSexMatchesNoChoiceButAll() {
        for sex in ProfileSex.allCases {
            #expect(!handles(sex, of: everyone).contains("@n"))
        }
    }

    @Test func theOrderOfTheFriendsIsKept() {
        let twoFemales = [friend("@f2", .female), friend("@f1", .female)]

        #expect(handles(.female, of: twoFemales) == ["@f2", "@f1"])
    }

    @Test func noFriendsGiveNoFriends() {
        let filters: [ProfileSex?] = [nil, .male, .female, .other]

        for filter in filters {
            #expect(handles(filter, of: []).isEmpty)
        }
    }
}

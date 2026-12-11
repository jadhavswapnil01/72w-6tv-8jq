package com.example.saarthi_core

import kotlin.test.Test
import kotlin.test.assertEquals

class ConfigChangeTest {
    private val alice = CoreConfig(baseUrl = "https://x.ngrok.app/api", authToken = "t1", userId = "alice")

    @Test
    fun theSameConfigChangesNothing() {
        assertEquals(ConfigChange(newUser = false, newCredentials = false), ConfigChange.of(alice, alice.copy()))
    }

    @Test
    fun aNewTokenForTheSameUserKeepsTheirScore() {
        assertEquals(ConfigChange(newUser = false, newCredentials = true), ConfigChange.of(alice, alice.copy(authToken = "t2")))
    }

    @Test
    fun anotherUserOrSignOutForgetsThePreviousUsersScore() {
        assertEquals(ConfigChange(newUser = true, newCredentials = true), ConfigChange.of(alice, alice.copy(userId = "bob", authToken = "t9")))
        assertEquals(ConfigChange(newUser = true, newCredentials = true), ConfigChange.of(alice, alice.copy(userId = "", authToken = "")))
    }

    @Test
    fun theFirstConfigIsNewCredentialsForNoOneBefore() {
        assertEquals(ConfigChange(newUser = false, newCredentials = true), ConfigChange.of(null, alice))
    }
}

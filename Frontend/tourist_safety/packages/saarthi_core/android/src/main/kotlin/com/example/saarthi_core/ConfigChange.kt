package com.example.saarthi_core

/**
 * What a new [CoreConfig] invalidates. Pure.
 *
 * [newUser]: another user signed in, or the user signed out (empty user id). The previous
 * user's score carries health reasons and their last place, so it must not outlive them.
 * [newCredentials]: the token or server changed, so an earlier "sign in again" no longer holds.
 */
data class ConfigChange(val newUser: Boolean, val newCredentials: Boolean) {
    companion object {
        fun of(old: CoreConfig?, new: CoreConfig): ConfigChange = ConfigChange(
            newUser = old != null && old.userId != new.userId,
            newCredentials = old != new,
        )
    }
}

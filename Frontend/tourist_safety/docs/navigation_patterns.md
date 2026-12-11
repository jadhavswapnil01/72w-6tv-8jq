# Navigation and presentation patterns

One decision table so every screen moves the same way for the same kind of move.

## Which pattern, when

| Pattern | Use it when | Saarthi uses it for | Code |
|---|---|---|---|
| **Platform transition** (default) | Going deeper: list to detail, button to page | Almost every pushed page. Android: platform push + predictive-back preview. iOS: slide | `pageTransitionsTheme` in `app_theme.dart` |
| **Hero / shared element** | The same thing (an avatar) is on both pages | Home button to Profile; group card, chat header to Group; chat header to Person | `SharedAvatar`, `AvatarTags` (`core/ui/shared_avatar.dart`) |
| **Collapsing header** | An identity page scrolls and the identity should stay | Profile, Group, Person | `CollapsingAvatarHeader`, `HeaderIdentity` (`core/ui/collapsing_header.dart`) |
| **Fade through** | Moving between peers with no parent/child feeling | Welcome, Login, Register | `AppPages.fadeThrough` |
| **Rise up** (shared axis, vertical) | A full-screen task that is dismissed, not "navigated back" from | SOS | `AppPages.of(AppTransition.riseUp, ...)` |
| **Shared axis, horizontal** | Steps of one flow, forward and back | Reserved: registration/setup if they become routes (they step inside one page today) | `AppPages.sharedAxis` |
| **Bottom card** | A glance or one quick choice; the page behind stays | Member info, invite QR, end date, report reasons | `showQuickCard` (`core/ui/presentation.dart`) |
| **Text card** | One short text to type | Group description | `showTextCard` |
| **Dialog** | A decision that must be read; irreversible actions; safety-critical confirmations | Send group SOS, delete, leave, log out | `confirmAction`, `confirmGroupSos` |
| **Inline expand** | More lines of text that is already on the page | Group description "Read more", link list "Show all" | `InlineExpand` |
| **Container transform** | A card grows into its own page and the card is on the same Navigator | Not used with go_router pages (the `animations` package's `OpenContainer` owns its route). Candidate for the photo viewer | `OpenContainer` |

## Rules

1. **One way to open a screen: the router.** `context.push(Routes.x(...))` or `context.go`. No
   `Navigator.push(MaterialPageRoute(...))` for a screen that has (or should have) a route: it
   gets a different back stack, no deep link, a different transition. Results still work:
   `final changed = await context.push<bool>(...)` completes with what the page pops.
2. **Dialogs and cards use `showDialog` / `showModalBottomSheet`** (they are not routes in the
   router's sense and need none).
3. **A hero tag exists once per route.** Tabs share one route (`MainShell`), so a tag may appear
   on only one tab page per id. Never tag the avatars next to chat messages.
4. **Side effects do not go in `redirect`.** `redirect` may run many times per navigation. Use
   `onEnter` (once per navigation) for "when this link opens, also do X".
5. **Remove animations is respected** by `SharedAvatar`, `AppPages` and `InlineExpand`
   (they skip the motion). The scroll-linked header is direct manipulation and is left as is.
6. **Predictive back (Android 14+).** Needs `android:enableOnBackInvokedCallback="true"` and a
   theme that does not override Android's builder. `CustomTransitionPage` routes (the fade-through
   and rise-up ones) do not get the preview; keep their number small.
7. **Do not reuse a page for a glance.** If it is a sentence, a QR code and two buttons, it is a
   card. If it has its own scrolling and its own back stack, it is a page.

## Not done yet (needs files I have not seen)

* Alert detail as a bottom card from the Home carousel (`alert_detail_screen.dart`,
  `alerts_carousel.dart`).
* Groups tab to group page through the router and the QR scanner as a route (`groups_screen.dart`).
* Photo viewer as a Hero page instead of a dialog (`showGroupPhoto`).

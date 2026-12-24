"""What Saarthi understands of a journey (design 3 and 4): where the traveller is, what they are doing, since when, how sure that is and why.

    observe      what was seen, said or tapped; put down once, never changed
    timeline     positions and movement become stays and moves
    naming       a stay gets the name of a place, with how sure that is
    state        plan, stays, words and the clock become one small state for every screen
    keep         reads and writes all this for one person

Only `keep` touches the database. The others are plain functions of what they are given: the same day read again gives the same
state, whatever arrived late or twice, and a day that was recorded can be read again after every change of the rules."""

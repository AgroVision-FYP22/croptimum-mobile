# ADR 0024: Let a developer choose where the Synthesizer and the Judge run

Status: **Accepted for development builds only.** Date: 25 December 2026.

## Context

The phone and the cloud each write and judge as one step ([ADR 0020](0020-answering-synthesizer.md), [ADR 0023](0023-cloud-written-answers.md)). An evaluation needs each part apart: how good is the phone's writer to a stronger Judge, and what does the phone's Judge make of a stronger writer? `POST /edge/finalizations` always did both, and its rule is that unjudged text never leaves the engine.

## Decision

1. **Two selectors** on the assistant screen, Synthesizer and Judge, each Auto, Phone or Cloud. Auto is the default and changes nothing. Both sites are chosen or neither: the first choice puts the other one on the phone, and Auto on one resets both. With one left open, a test would not say what it measured.
2. **Off unless built in.** `--dart-define=CROPTIMUM_ANSWER_SITES=true` shows them. A release build has neither the controls nor the behaviour, whatever is defined.
3. **The server must agree.** A request may name a `stage`: `write` returns one draft in `unjudgedDraft`, never in `finalText`; `judge` rules once on a `draft` the phone sends, through every gate, the regulatory screen included. The engine refuses both unless `EDGE_SPLIT_FINALIZATION_ENABLED=true`, which is off by default. A request without a stage is unchanged.
4. **Every pair works alike,** in `ChosenSitesFinalizer`: the evidence gate checks the facts, one draft is written, one ruling is made. There is no redraft and no revision, also when both are in the cloud, so the four pairs can be compared. That makes "Cloud and Cloud" stricter than Auto, where the cloud may fix its own draft once.
5. **No fallback.** A chosen part that cannot run is reported as unavailable, with the reason, and the farmer reads the checked facts alone. That includes the cloud when it is off, not signed in, without consent, or the results used a location that is not shared; the same conditions as in ADR 0023 (`cloudObstacle`). A cloud writer that fell back to its template, or a cloud Judge that is switched off, also counts as unavailable.
6. **What still applies to every pair:** the checked facts are always below the answer, and a draft that names a banned or restricted pesticide is refused. The phone's fixed rules (`answerFault`) apply when the phone writes or judges. When the cloud does both, its own code checks take their place, as in Auto: the phone's rules forbid any amount or a second paragraph, so they would refuse every cloud answer whatever the Judge said.
7. **The Judge is asked even when a fixed rule has refused the draft.** The answer is refused all the same, but the Judge is then measured on every draft and not only on those the rules let through.
8. **A Judge approves only what it saw.** An approved cloud reply must be the draft, with at most the server's fixed safety lines before it; anything else counts as unavailable.
9. **What the cloud Judge is sent about a phone answer: the answer alone,** not the facts shown below it. The phone Judge reads the same, so the two verdicts are about the same text. Those facts come from the app's templates, and the cloud checks would refuse them as amounts without a citation, which says nothing about the Synthesizer. The cloud Judge still gets every task result to check against.
10. **The development card** under the answer shows both sites, the end, the draft, the rule that refused it, the verdict, its reason and what the Judge read. A draft that did not pass is titled "Draft, NOT an approved answer".

`AnsweringFinalizer` and `ChosenSitesFinalizer` use the same two parts, `LocalAnswerSynthesizer` and `LocalAnswerJudge`. No prompt, adapter or threshold changed.

## Known mismatches

These are what such a test shows, not faults to hide:

- The phone Judge was trained on English answers of at most three sentences without amounts, over at most 1,700 characters of facts. A cloud answer is longer and holds doses that those facts leave out.
- The cloud Judge expects a complete answer with fact markers. A short phone answer has none, and the cloud's coverage check can object that something important is not said, although the farmer reads it in the facts below.
- The cloud refuses a phone disease result that carries official products. Those questions work only when the disease task itself ran in the cloud.
- The phone Judge gives no reason, only PASS or ABSTAIN.
- For an emergency question, the server's safety lines come with its ruling and not with its draft. "Cloud writes, Phone judges" does not show them.
- Both cloud parts of "Cloud and Cloud" are separate requests, and each run writes a new draft, so two pairs never judge exactly the same words.

## Live run, 25 December 2026

Five disease and weather questions, each asked with all four pairs, and the whole set run twice. The engine, the backend and an empty database ran on a Mac, with the engine's real cloud models. The phone's model and its trained adapters ran on the same Mac through `llama-server`, not on a phone. Every weather and disease task ran in the cloud.

| Synthesizer | Judge | Run 1 shown | Run 2 shown | What happened |
|---|---|---|---|---|
| Phone | Phone | 5 of 5 | 5 of 5 | The Judge passed all |
| Phone | Cloud | 5 of 5 | 5 of 5 | The Judge passed all, with a reason each time |
| Cloud | Phone | 0 of 5 | 0 of 5 | The Judge passed all; the phone's fixed rule `tooLong` refused all |
| Cloud | Cloud | 4 of 5 | 5 of 5 | One draft cited the wrong fact for the chance of rain, and was refused |

With the setting off on the server, the same questions gave "unavailable" for all three pairs with a cloud part, never a phone replacement, and Phone and Phone still worked.

What this does and does not show:

- **The phone Judge passed all 20 drafts it read,** also a cloud answer with a Mancozeb dose, although amounts are left out of the facts it is given. It could not have checked that dose. In this run it stopped nothing, so its PASS is weak evidence. No deliberately wrong draft was tried.
- **"Cloud writes, Phone judges" measures the Judge's verdict, not a usable product path.** Any second paragraph breaks `tooLong`, and the cloud adds a source or contact footer to its answers. The verdict is on the development card.
- The phone wrote the same five drafts in both runs, so the cloud Judge ruled on five different phone drafts, not ten.
- Five questions are too few for a rate, and none of them came from a test set.

To repeat it, see `CROPTIMUM_LIVE_SITES` in `apps/mobile/test/full_pipeline_live_test.dart`.

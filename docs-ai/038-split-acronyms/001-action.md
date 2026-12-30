# 038 — Joining split acronyms: Action Log

Recognition keeps the original letter case until the spelling pass can tell a run of capitals from ordinary prose. This lets the all-caps setting lowercase surrounding words while keeping recognized acronyms intact. Explicit vocabulary spellings take priority. The change is to the text used for dictation and optional cleanup, not the saved raw transcript or the model’s hint list.

The [History comparison](000-plan.md#evidence-before-implementation) favored joining unfamiliar runs of three to six capitals next to Han text. Checks cover choices and enumeration, addresses, common terms, user spellings and the all-caps setting. Context cannot settle every ambiguous list, so an unknown pair or an unknown run in English remains separate.

An English article or pronoun can look exactly like a spelled letter, especially when the recognizer prints everything in capitals. Use explicit choice cues before joining a run. In article contexts, consider a known name after the article before falling back to an unknown Chinese-adjacent acronym. Don’t search arbitrary suffixes. This favors “a GPU” in mixed speech without turning every “X Y Z” into a name. These are cues, not a grammar: for an ambiguous label without context, the original recording and raw transcript still matter.

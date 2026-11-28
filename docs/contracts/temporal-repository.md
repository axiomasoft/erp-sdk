# Temporal repository contract

Version: `it7-temporal/1`. Owner: axioma_data temporal repository maintainer.
Producer: authorized reference/content commands; consumers: tax resolver/reporting/
finance. Норматив — этот файл, основания 01 §3.8/§6 и I3/I4.

## Supersede and read

TemporalRepository.supersede(newVersion, supersedes: IDs) — единственный write path.
Scope фиксирован org или validated content namespace; foreign ID denied. Active
version → retired knowledge interval + appended successor атомарно, old business
validTo сохраняется. Закрытие valid interval делается bounded copy + adjacent
successor в одной outer data transaction, не UPDATE исторических атрибутов.
Validate non-overlap/key/interval/reference перед commit, conflict → rollback.

asOf(validAt, knowledgeAt) различает business calendar date и UTC instant с
microsecond precision. Null knowledgeAt = current knowledge, не historical proof.
Early-bound account_version_id/rule_version_id в posted records неизменяемы;
late binding только явно маркированная аналитика текущей структуры.
Invalid intervals/foreign versions denied; retry conflict требует reread, не
удаление history. Current public TemporalRepository уже имеет эти методы;
контракт не вводит ещё один storage API.

## Acceptance

Repository owner: ретро-version меняет current knowledge, historical asOf старого
knowledge возвращает старую версию; failed supersede атомарно не меняет history.
Закрытый период не reopening от content supersede — P7 workflow.

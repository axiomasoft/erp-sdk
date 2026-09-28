"""Extract provider-owned model metadata without conversation reasoning/content."""
from pathlib import Path
import hashlib
import json
import sqlite3
import sys

OUT = Path(__file__).resolve().parent


def main():
    session_id = sys.argv[1]
    prefix = sys.argv[2] if len(sys.argv) > 2 else 'grok'
    matches = list((Path.home() / '.cursor/chats').glob('*/' + session_id + '/store.db'))
    assert len(matches) == 1
    database = matches[0]
    connection = sqlite3.connect('file:' + str(database) + '?mode=ro', uri=True)
    value = connection.execute('SELECT value FROM meta WHERE key=?', ('0',)).fetchone()[0]
    native = json.loads(bytes.fromhex(value))
    assert native['agentId'] == session_id
    request = json.loads((OUT / (prefix + '-request.json')).read_text())
    prompt = request['argv'][-1]
    user_prompt_ids = []
    records = []
    tool_calls = []
    for blob_id, raw in connection.execute('SELECT id,data FROM blobs'):
        try:
            message = json.loads(raw)
        except (ValueError, UnicodeDecodeError):
            continue
        if not isinstance(message, dict):
            continue
        if message.get('role') == 'user':
            content = message.get('content', [])
            text = content if isinstance(content, str) else '\n'.join(
                b.get('text', '') for b in content if isinstance(b, dict))
            if prompt in text:
                user_prompt_ids.append(blob_id)
        if message.get('role') != 'assistant':
            continue
        models = []
        for block in message.get('content', []):
            if isinstance(block, dict):
                if block.get('type') == 'tool-call':
                    tool_calls.append({'tool_name': block.get('toolName'),
                                       'tool_call_id': block.get('toolCallId'),
                                       'args': block.get('args')})
                model = block.get('providerOptions', {}).get('cursor', {}).get('modelName')
                if model:
                    models.append(model)
        if models:
            records.append({'blob_id': blob_id, 'blob_sha256': hashlib.sha256(raw).hexdigest(),
                            'role': 'assistant', 'model_names': sorted(set(models)),
                            'model_provider_message_id': message.get('providerOptions', {}).get('cursor', {}).get('modelProviderMessageId')})
    assert user_prompt_ids, 'No provider-owned message matching this exact request'
    assert records and all(r['model_names'] == ['grok-4.7-high'] for r in records)
    assert all(c['tool_name'] in {'Read', 'Grep', 'Glob', 'LS'} for c in tool_calls), 'Reviewer used a tool outside read/search'
    forbidden = ('P9.1-sol-audit.md', 'P9.1/coverage.json', 'P9.1/fixes.json', 'P9.1/validation.json')
    independent = prefix in {'grok', 'grok-continue', 'grok-coverage'}
    if independent:
        assert not any(name in str(c['args']) for name in forbidden for c in tool_calls), 'First review directly requested prior findings'
    result = {'schema_version': 'p92-provider-owned-model-proof/v1',
              'source': 'Cursor native session database assistant providerOptions.cursor.modelName',
              'source_database': str(database), 'session_id': session_id,
              'native_session_metadata': {k: native[k] for k in ('agentId', 'mode', 'isRunEverything', 'createdAt')},
              'native_meta_file': json.loads((database.parent / 'meta.json').read_text()),
              'exact_request_message_blob_ids': user_prompt_ids,
              'request_sha256': hashlib.sha256((OUT / (prefix + '-request.json')).read_bytes()).hexdigest(),
              'response_model': 'grok-4.7-high', 'response_effort': 'high',
              'assistant_provider_metadata': records,
              'provider_tool_calls': tool_calls,
              'read_only_tool_names': sorted({c['tool_name'] for c in tool_calls}),
              'prior_report_direct_reads': [] if independent else 'Reconciliation stage may read P9.1 outputs.',
              'note': 'Only formal provider metadata extracted; no reasoning or assistant conversation content copied.'}
    (OUT / (prefix + '-proof.json')).write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'session_id': session_id, 'provider_model': result['response_model'], 'assistant_metadata_records': len(records)}))


if __name__ == '__main__':
    main()

import {
  CredentialManager,
  supportsDirectVision,
} from '@/data/credentialStore';
import { JournalEngine } from '@/data/journalStore';
import {
  DEFAULT_STEALTH_PASSCODE,
  useStealthStore,
} from '@/data/stealthStore';
import {
  createMemorySecretBackend,
  createMemoryStorageBackend,
} from '@/data/storageBackend';
import { buildSceneWindows, createManualMessage } from '@/domain/importers';
import { AiService } from '@/services/aiService';
import { OrganizeRunner } from '@/services/organizeRunner';

function makeJsonResponse(body: unknown, status = 200): Response {
  const raw = JSON.stringify(body);
  return {
    status,
    ok: status >= 200 && status < 300,
    json: async () => body,
    text: async () => raw,
  } as Response;
}

describe('服务商共享密钥、AI 隐私短编号映射与断点续传分幕引擎', () => {
  test('同一服务商 API Key 保存一次可跨三大功能自动同步复用，并准确区分多模态能力', async () => {
    const creds = new CredentialManager(createMemorySecretBackend());
    await creds.writeFeatureConfig('batch', {
      provider: 'deepseek',
      base: 'https://api.deepseek.com',
      model: 'deepseek-chat',
      apiKey: 'sk-old-ds',
    });
    await creds.writeProviderCredential('deepseek', 'sk-updated-ds');

    const batchCfg = await creds.readFeatureConfig('batch');
    expect(batchCfg?.apiKey).toBe('sk-updated-ds');
    expect(supportsDirectVision(batchCfg!)).toBe(false);
    expect(
      supportsDirectVision({
        provider: 'google',
        base: 'https://generativelanguage.googleapis.com/v1beta/openai',
        model: 'gemini-2.5-flash',
      }),
    ).toBe(true);
  });

  test('Gemini 提炼请求自动启用 json_schema、使用 m1/e1/c1 短编号脱敏并精确还原主键', async () => {
    const prevContext = createManualMessage('微信', '我', '你平时爱喝什么奶茶？', {
      time: '2026-11-01T07:55:00Z',
    });
    const msg = createManualMessage('微信', '她', '我喜欢喝桂花乌龙。', {
      time: '2026-11-01T08:00:00Z',
    });

    const mockFetch: typeof fetch = async (_url, init) => {
      const bodyStr = String(init?.body ?? '');
      const parsedBody = JSON.parse(bodyStr);
      expect(parsedBody.response_format?.type).toBe('json_schema');
      expect(bodyStr).not.toContain(msg.id);
      expect(bodyStr).not.toContain('mem-existing-1');
      expect(bodyStr).toContain('m1');
      expect(bodyStr).toContain('e1');
      expect(bodyStr).toContain('c1');
      return makeJsonResponse({
        choices: [
          {
            message: {
              content: JSON.stringify({
                facts: [
                  {
                    source: 'm1',
                    action: 'append',
                    targetRef: 'e1',
                    suggestedAction: 'append',
                    section: 'likes',
                    slot: '奶茶',
                    summary: '茉莉奶绿，桂花乌龙',
                    about: 'her',
                    kind: 'fact',
                    startedOn: '',
                    reason: '她亲口补充喜欢的奶茶口味',
                  },
                ],
              }),
            },
          },
        ],
      });
    };

    const ai = new AiService(
      {
        provider: 'google',
        base: 'https://generativelanguage.googleapis.com/v1beta/openai',
        model: 'gemini-4-hydrogen',
        apiKey: 'gm-test',
      },
      mockFetch,
    );

    const facts = await ai.extractSingleSlice(
      [msg],
      [{ id: 'mem-existing-1', section: 'likes', slot: '奶茶', summary: '茉莉奶绿' }],
      [prevContext],
    );
    expect(facts).toHaveLength(1);
    expect(facts[0].source).toBe(msg.id);
    expect(facts[0].action).toBe('append');
    expect(facts[0].targetId).toBe('mem-existing-1');
    expect(facts[0].section).toBe('likes');
    expect(facts[0].about).toBe('her');
  });

  test('断点续传分幕引擎：支持串行目录协同、429 退避重试、中途暂停、冷启动恢复与失败幕单独重试', async () => {
    const sharedStorage = createMemoryStorageBackend();
    let journal = await JournalEngine.open(sharedStorage);
    const person = await journal.addPerson('小禾');
    const who = person.id;

    // 构造间隔 2 小时的 4 幕对话（包含占位符，全部保留给 AI）
    const msgs = [];
    for (let s = 0; s < 4; s++) {
      msgs.push(
        createManualMessage('微信', '她', '[表情]', {
          time: `2026-11-01T0${s * 2}:00:00Z`,
        }),
        createManualMessage('微信', '她', `第 ${s} 幕事实：我喜欢花品种 ${s}`, {
          time: `2026-11-01T0${s * 2}:05:00Z`,
        }),
      );
    }
    await journal.importMessages(who, msgs);

    const scenes = buildSceneWindows(journal.getUnorganizedMessages(who));
    expect(scenes).toHaveLength(4);
    expect(scenes[0]).toHaveLength(2);

    await OrganizeRunner.start(journal, who, scenes, {
      base: 'https://generativelanguage.googleapis.com/v1beta/openai',
      model: 'gemini-4-hydrogen',
    });

    // 第 1 轮：先遇到一次 429 限流并自动退避重试成功，处理完第 0 幕后取消模拟暂停
    let round1Calls = 0;
    const runner1 = new OrganizeRunner(
      journal,
      new AiService(
        {
          provider: 'google',
          base: 'https://generativelanguage.googleapis.com/v1beta/openai',
          model: 'gemini-4-hydrogen',
          apiKey: 'gm-key',
        },
        async () => {
          round1Calls += 1;
          if (round1Calls === 1) {
            return makeJsonResponse(
              { error: { code: 'rate_limit_exceeded', message: 'Too Many Requests' } },
              429,
            );
          }
          return makeJsonResponse({
            choices: [
              {
                message: {
                  content: JSON.stringify({
                    facts: [
                      {
                        source: 'm2',
                        action: 'save',
                        targetRef: '',
                        suggestedAction: '',
                        section: 'likes',
                        slot: '花',
                        summary: '品种 0',
                        about: 'her',
                        kind: 'fact',
                        startedOn: '',
                        reason: '她自述喜欢的花品种',
                      },
                    ],
                  }),
                },
              },
            ],
          });
        },
      ),
    );
    await runner1.advance({
      concurrency: 1,
      rateLimitRetryDelayMs: 0,
      isCancelled: () => round1Calls >= 2,
    });
    expect(round1Calls).toBe(2);
    expect(journal.organizeCheckpoint?.done).toEqual([0]);

    // 模拟冷启动重开存储后端，第 2 幕模拟一次 HTTP 503 网络错误；验证每幕能看到上一幕最新 existingMemories
    journal = await JournalEngine.open(sharedStorage);
    expect(journal.organizeCheckpoint?.done).toEqual([0]);

    let round2Calls = 0;
    const runner2 = new OrganizeRunner(
      journal,
      new AiService(
        {
          provider: 'google',
          base: 'https://generativelanguage.googleapis.com/v1beta/openai',
          model: 'gemini-4-hydrogen',
          apiKey: 'gm-key',
        },
        async (_url, init) => {
          round2Calls += 1;
          const reqBody = JSON.parse(String(init?.body ?? '{}'));
          const userPayload = JSON.parse(reqBody.messages[1].content);
          const text: string = userPayload.messages[1].text;
          if (text.includes('品种 2')) {
            return makeJsonResponse({ error: { message: 'Unavailable' } }, 503);
          }
          const idx = text.slice(-1);
          const existing = userPayload.existingMemories[0];
          expect(existing.ref).toBe('e1');
          return makeJsonResponse({
            choices: [
              {
                message: {
                  content: JSON.stringify({
                    facts: [
                      {
                        source: 'm2',
                        action: 'append',
                        targetRef: 'e1',
                        suggestedAction: 'append',
                        section: 'likes',
                        slot: '花',
                        summary: `${existing.summary}，品种 ${idx}`,
                        about: 'her',
                        kind: 'fact',
                        startedOn: '',
                        reason: '追加她喜欢的花品种',
                      },
                    ],
                  }),
                },
              },
            ],
          });
        },
      ),
    );
    await runner2.advance({ concurrency: 1, rateLimitRetryDelayMs: 0 });
    expect(round2Calls).toBe(3);
    expect(journal.organizeCheckpoint?.phase).toBe('partial');
    expect(journal.organizeCheckpoint?.done).toEqual([0, 1, 3]);
    expect(journal.organizeCheckpoint?.failed).toEqual([2]);

    // 第 3 轮：仅重试失败的第 2 幕，完成后验证 4 个花品种已合并在同一条记录且未整理数清零
    let retryCalls = 0;
    const runner3 = new OrganizeRunner(
      journal,
      new AiService(
        {
          provider: 'google',
          base: 'https://generativelanguage.googleapis.com/v1beta/openai',
          model: 'gemini-4-hydrogen',
          apiKey: 'gm-key',
        },
        async (_url, init) => {
          retryCalls += 1;
          const reqBody = JSON.parse(String(init?.body ?? '{}'));
          const userPayload = JSON.parse(reqBody.messages[1].content);
          const existing = userPayload.existingMemories[0];
          return makeJsonResponse({
            choices: [
              {
                message: {
                  content: JSON.stringify({
                    facts: [
                      {
                        source: 'm2',
                        action: 'append',
                        targetRef: 'e1',
                        suggestedAction: 'append',
                        section: 'likes',
                        slot: '花',
                        summary: `${existing.summary}，品种 2`,
                        about: 'her',
                        kind: 'fact',
                        startedOn: '',
                        reason: '补齐她喜欢的花品种',
                      },
                    ],
                  }),
                },
              },
            ],
          });
        },
      ),
    );
    await OrganizeRunner.resume(journal);
    await runner3.advance({ rateLimitRetryDelayMs: 0 });
    expect(retryCalls).toBe(1);
    expect(journal.organizeCheckpoint?.phase).toBe('complete');
    expect(journal.getUnorganizedMessages(who)).toHaveLength(0);

    const flowers = journal
      .getMemories(who)
      .filter((f) => f.status === 'saved' && f.slot === '花');
    expect(flowers).toHaveLength(1);
    expect(flowers[0].summary).toContain('品种 0');
    expect(flowers[0].summary).toContain('品种 1');
    expect(flowers[0].summary).toContain('品种 2');
    expect(flowers[0].summary).toContain('品种 3');
  });

  test('回复模块隐蔽解锁状态机：默认隐藏、口令校验解锁、支持修改自定义口令与一键重锁', async () => {
    const secretBackend = createMemorySecretBackend();
    useStealthStore.setState({
      assistantUnlocked: false,
      passcode: DEFAULT_STEALTH_PASSCODE,
    });

    expect(useStealthStore.getState().assistantUnlocked).toBe(false);
    expect(
      await useStealthStore.getState().verifyAndUnlock('wrong', secretBackend),
    ).toBe(false);
    expect(useStealthStore.getState().assistantUnlocked).toBe(false);

    expect(
      await useStealthStore
        .getState()
        .verifyAndUnlock(DEFAULT_STEALTH_PASSCODE, secretBackend),
    ).toBe(true);
    expect(useStealthStore.getState().assistantUnlocked).toBe(true);

    await useStealthStore.getState().updatePasscode('love99', secretBackend);
    useStealthStore.getState().lockAssistant();
    expect(useStealthStore.getState().assistantUnlocked).toBe(false);

    expect(
      await useStealthStore
        .getState()
        .verifyAndUnlock(DEFAULT_STEALTH_PASSCODE, secretBackend),
    ).toBe(false);
    expect(
      await useStealthStore.getState().verifyAndUnlock('love99', secretBackend),
    ).toBe(true);
  });

  test('模型目录查询兼容标准 OpenAI /models 与阿里云百炼兼容模式目录结构', async () => {
    let requestedUrl = '';
    const ai = new AiService(
      {
        provider: 'qwen',
        base: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
        model: 'qwen-plus',
        apiKey: 'sk-bailian',
      },
      async (url) => {
        requestedUrl = String(url);
        return makeJsonResponse({
          data: [
            { id: 'qwen-plus' },
            { id: 'qwen-vl-max' },
            { id: 'text-embedding-v3' },
          ],
        });
      },
    );

    const textModels = await ai.fetchAvailableModels(false);
    expect(requestedUrl).toBe(
      'https://dashscope.aliyuncs.com/compatible-mode/v1/models',
    );
    expect(textModels).toEqual(['qwen-plus', 'qwen-vl-max']);

    const visionModels = await ai.fetchAvailableModels(true);
    expect(visionModels).toEqual(['qwen-vl-max']);
  });
});

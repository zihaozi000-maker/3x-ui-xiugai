import { useEffect, useMemo, useState } from 'react';
import { useTranslation } from 'react-i18next';
import { Alert, Button, Divider, Form, Input, InputNumber, Modal, Radio, Select, Space, Typography, message } from 'antd';

import { PRESET_FALLBACK } from '@/lib/xray/inbound-presets';
import {
  RELAY_ENTRY_PRESETS,
  applyRelayToTemplate,
  buildRelayInboundPayload,
  buildRelayRule,
  isFragileRelayLanding,
  landingOutboundFromLink,
  landingOutboundFromManual,
  parseLandingEndpoint,
  uniqueOutboundTag,
  type LandingManualInput,
  type LandingProtocol,
  type RelayOutbound,
} from '@/lib/xray/relay';
import { XrayConfigPayloadSchema } from '@/schemas/xray';
import { HttpUtil, RandomUtil } from '@/utils';

interface RelayWizardModalProps {
  open: boolean;
  onClose: () => void;
  onCreated: () => void;
}

const LANDING_PROTOCOLS: { value: LandingProtocol; label: string }[] = [
  { value: 'vless', label: 'VLESS' },
  { value: 'vmess', label: 'VMess' },
  { value: 'trojan', label: 'Trojan' },
  { value: 'shadowsocks', label: 'Shadowsocks' },
  { value: 'socks', label: 'SOCKS5' },
  { value: 'http', label: 'HTTP' },
];

const SS_METHODS = [
  '2022-blake3-aes-256-gcm',
  '2022-blake3-aes-128-gcm',
  'aes-256-gcm',
  'aes-128-gcm',
  'chacha20-ietf-poly1305',
];

// Protocols whose landing config can be filled by pasting a share link.
const LINKABLE = new Set<LandingProtocol>(['vless', 'vmess', 'trojan', 'shadowsocks']);

export default function RelayWizardModal({ open, onClose, onCreated }: RelayWizardModalProps) {
  const { t } = useTranslation();
  const [messageApi, messageContextHolder] = message.useMessage();
  const [busy, setBusy] = useState(false);

  // Entry (the relay inbound users connect to).
  const [entryPresetId, setEntryPresetId] = useState(RELAY_ENTRY_PRESETS[0]?.id ?? '');
  const [remark, setRemark] = useState('');
  const [port, setPort] = useState<number>(() => RandomUtil.randomInteger(10000, 60000));

  // Landing (where traffic exits).
  const [landingProtocol, setLandingProtocol] = useState<LandingProtocol>('vless');
  const [inputMode, setInputMode] = useState<'link' | 'manual'>('link');
  const [link, setLink] = useState('');
  const [address, setAddress] = useState('');
  const [landingPort, setLandingPort] = useState<number>(443);
  const [uuid, setUuid] = useState('');
  const [password, setPassword] = useState('');
  const [ssMethod, setSsMethod] = useState(SS_METHODS[0]);
  const [user, setUser] = useState('');
  const [pass, setPass] = useState('');
  // Landing reachability test (relay host → landing IP:port).
  const [testing, setTesting] = useState(false);
  const [testResult, setTestResult] = useState<{ ok: boolean; delay?: number; error?: string } | null>(null);

  useEffect(() => {
    if (!open) return;
    setBusy(false);
    setTesting(false);
    setTestResult(null);
    setEntryPresetId(RELAY_ENTRY_PRESETS[0]?.id ?? '');
    setRemark('');
    setPort(RandomUtil.randomInteger(10000, 60000));
    setLandingProtocol('vless');
    setInputMode('link');
    setLink('');
    setAddress('');
    setLandingPort(443);
    setUuid('');
    setPassword('');
    setSsMethod(SS_METHODS[0]);
    setUser('');
    setPass('');
  }, [open]);

  const canLink = LINKABLE.has(landingProtocol);
  const effectiveMode = canLink ? inputMode : 'manual';

  const entryPreset = useMemo(
    () => RELAY_ENTRY_PRESETS.find((p) => p.id === entryPresetId) ?? RELAY_ENTRY_PRESETS[0],
    [entryPresetId],
  );

  // Legacy SS (non-2022) / VMess landing → non-blocking stability hint.
  // Link mode judges the pasted link; before a link parses, fall back to the
  // selected protocol (SS cipher unknown yet → no hint).
  const landingFragile = useMemo(() => {
    const fromLink = effectiveMode === 'link' ? landingOutboundFromLink(link, 'relay-check') : null;
    return isFragileRelayLanding(
      fromLink ??
        landingOutboundFromManual(
          {
            protocol: landingProtocol,
            address: '',
            port: 0,
            method: effectiveMode === 'manual' ? ssMethod : undefined,
          },
          'relay-check',
        ),
    );
  }, [effectiveMode, link, landingProtocol, ssMethod]);

  // When the user pastes into the landing-address box, try to auto-split a
  // host:port[:user:pass] or user:pass@host:port endpoint into the separate
  // fields. A plain hostname just sets the address. Recognized creds also
  // fill user/pass (for SOCKS/HTTP landings).
  const onLandingAddressChange = (value: string) => {
    const parsed = parseLandingEndpoint(value);
    if (!parsed) {
      setAddress(value);
      return;
    }
    setAddress(parsed.address);
    if (parsed.port) setLandingPort(parsed.port);
    if (parsed.user !== undefined) setUser(parsed.user);
    if (parsed.pass !== undefined) setPass(parsed.pass);
    // 带协议头的完整 URL(如 socks5://user@host:port)自动切换落地协议。
    if (parsed.protocol) setLandingProtocol(parsed.protocol);
  };

  // Build the landing outbound (with a finalized unique tag) from the current
  // inputs. Returns an error key when the inputs are incomplete/unparseable.
  function buildLanding(existingTags: string[]): { outbound: RelayOutbound } | { error: string } {
    const tag = uniqueOutboundTag(existingTags, `relay-${landingProtocol}`);
    if (effectiveMode === 'link') {
      const ob = landingOutboundFromLink(link, tag);
      if (!ob) return { error: t('pages.inbounds.relay.badLink', { defaultValue: '落地分享链接无法解析' }) };
      return { outbound: ob };
    }
    if (!address.trim()) return { error: t('pages.inbounds.relay.needAddress', { defaultValue: '请填写落地地址' }) };
    const input: LandingManualInput = {
      protocol: landingProtocol,
      address: address.trim(),
      port: landingPort,
      id: uuid,
      password,
      method: ssMethod,
      user,
      pass,
    };
    return { outbound: landingOutboundFromManual(input, tag) };
  }

  // Probe whether the relay host can actually reach the landing server. Uses
  // the panel's TCP dial-probe (mode=tcp) on the built landing outbound — a
  // delay means relay → landing IP:port is reachable.
  // 探测落地是否可达。返回结果供 create 复用以做「建前强制校验」。
  const probeLanding = async (): Promise<{ ok: boolean; delay?: number; error?: string }> => {
    const built = buildLanding([]);
    if ('error' in built) {
      return { ok: false, error: built.error };
    }
    try {
      const fd = new FormData();
      fd.append('outbound', JSON.stringify(built.outbound));
      fd.append('mode', 'tcp');
      const msg = await HttpUtil.post('/panel/xray/testOutbound', fd);
      const obj = msg?.obj as { success?: boolean; delay?: number; error?: string } | undefined;
      if (msg?.success && obj?.success) {
        return { ok: true, delay: obj.delay };
      }
      return { ok: false, error: obj?.error || msg?.msg || t('pages.nodes.connectionFailed', { defaultValue: '连接失败' }) };
    } catch (e) {
      return { ok: false, error: String(e) };
    }
  };

  const testLanding = async () => {
    setTesting(true);
    setTestResult(null);
    try {
      const r = await probeLanding();
      setTestResult(r);
    } finally {
      setTesting(false);
    }
  };

  const create = async () => {
    if (!entryPreset) return;
    setBusy(true);
    try {
      // 0) 建前强制校验落地连通:落地端口错/服务没起时直接拦下,
      //    避免建出一个永远连不上的中转(落地端口会变,尤其是子节点重装后)。
      const probe = await probeLanding();
      if (!probe.ok) {
        setTestResult(probe);
        messageApi.error(
          t('pages.inbounds.relay.landingUnreachable', {
            defaultValue: '落地不可达,已中止创建。请先在下方点「测试落地连通」确认地址/端口正确:',
          }) + (probe.error ? ` ${probe.error}` : ''),
        );
        return;
      }

      // 1) Reality 密钥:只有 Reality 类入口才需要,别的协议不去取。
      let priv = '';
      let pub = '';
      if (entryPreset.needsRealityKeys) {
        const keyMsg = await HttpUtil.get('/panel/api/server/getNewX25519Cert');
        if (keyMsg?.success && keyMsg.obj) {
          const obj = keyMsg.obj as { privateKey: string; publicKey: string };
          priv = obj.privateKey;
          pub = obj.publicKey;
        } else {
          messageApi.error(t('pages.inbounds.relay.keyFailed', { defaultValue: '获取 Reality 密钥失败' }));
          return;
        }
      }

      // 1.5. TLS 类入口(如 vmess-ws-tls):域名与证书取自面板配置,不写死任何域名。
      //      规则与表单里的 domainFromCertPath 一致:证书路径 /cert/<目录>/xxx.pem 中,
      //      目录名含点才当域名用(像 "node"、"shared" 这种占位目录名不能当 SNI)。
      let tlsServerName = '';
      let tlsCertFile = '';
      let tlsKeyFile = '';
      if (entryPreset.needsDomain) {
        const setMsg = await HttpUtil.post('/panel/setting/all', undefined, { silent: true });
        const obj = (setMsg?.obj ?? {}) as {
          webCertFile?: string;
          webKeyFile?: string;
          webDomain?: string;
        };
        tlsCertFile = (obj.webCertFile ?? '').trim();
        tlsKeyFile = (obj.webKeyFile ?? '').trim();
        const m = tlsCertFile.replace(/\\/g, '/').match(/\/cert\/([^/]+)\//);
        const dirName = m && m[1].includes('.') ? m[1] : '';
        tlsServerName = (obj.webDomain ?? '').trim() || dirName;
        if (!tlsCertFile || !tlsKeyFile || !tlsServerName) {
          messageApi.error(
            t('pages.inbounds.relay.tlsMissing', {
              defaultValue:
                '这个入口协议需要域名与证书,但面板没配好证书(或证书目录名不是域名)。请先在「面板设置」里配好证书,再回来建中转。',
            }),
          );
          return;
        }
      }

      // 2) 取公共订阅 ID:让中转节点和原生节点落在同一订阅链接里,一键全拉。
      let commonSubId = '';
      const subMsg = await HttpUtil.get('/panel/api/server/getCommonSubId', undefined, { silent: true });
      if (subMsg?.success && typeof subMsg.obj === 'string') commonSubId = subMsg.obj;

      // Create the entry inbound, read back its server-generated tag.
      const payload = buildRelayInboundPayload(entryPreset, {
        remark: remark.trim() || t('pages.inbounds.relay.defaultRemark', { defaultValue: '中转' }),
        port,
        subId: commonSubId,
        realityPrivateKey: priv,
        realityPublicKey: pub,
        tlsServerName,
        tlsCertFile,
        tlsKeyFile,
      });
      const addMsg = await HttpUtil.post('/panel/api/inbounds/add', payload);
      if (!addMsg?.success) {
        messageApi.error(addMsg?.msg || t('pages.inbounds.relay.entryFailed', { defaultValue: '创建中转入站失败' }));
        return;
      }
      const relayTag = (addMsg.obj as { tag?: string } | null)?.tag;
      if (!relayTag) {
        messageApi.error(t('pages.inbounds.relay.noTag', { defaultValue: '未能获取中转入站标签' }));
        return;
      }

      // 3) Load the xray template, splice in the landing outbound + routing rule.
      const cfgMsg = await HttpUtil.post('/panel/xray/', undefined, { silent: true });
      if (!cfgMsg?.success || typeof cfgMsg.obj !== 'string') {
        messageApi.error(t('pages.inbounds.relay.loadCfgFailed', { defaultValue: '读取 Xray 配置失败（中转入站已建，请到 Xray 设置手动加路由）' }));
        return;
      }
      const parsedCfg = XrayConfigPayloadSchema.safeParse(JSON.parse(cfgMsg.obj));
      if (!parsedCfg.success) {
        messageApi.error(t('pages.inbounds.relay.loadCfgFailed', { defaultValue: '读取 Xray 配置失败（中转入站已建，请到 Xray 设置手动加路由）' }));
        return;
      }
      const cfg = parsedCfg.data;
      const existingTags = (cfg.xraySetting.outbounds ?? [])
        .map((o) => (o as { tag?: string }).tag)
        .filter((x): x is string => typeof x === 'string');

      const built = buildLanding(existingTags);
      if ('error' in built) {
        messageApi.error(built.error);
        return;
      }
      const rule = buildRelayRule(relayTag, built.outbound.tag);
      const nextSetting = applyRelayToTemplate(cfg.xraySetting, built.outbound, rule);

      // 4) Save the template and restart xray to apply.
      const saveMsg = await HttpUtil.post('/panel/xray/update', {
        xraySetting: JSON.stringify(nextSetting),
        outboundTestUrl: cfg.outboundTestUrl || 'https://www.google.com/generate_204',
      });
      if (!saveMsg?.success) {
        messageApi.error(saveMsg?.msg || t('pages.inbounds.relay.saveFailed', { defaultValue: '保存路由失败' }));
        return;
      }
      await HttpUtil.post('/panel/api/server/restartXrayService');

      messageApi.success(t('pages.inbounds.relay.created', { defaultValue: '中转已创建' }));
      onCreated();
      onClose();
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      {messageContextHolder}
      <Modal
        open={open}
        title={t('pages.inbounds.relay.title', { defaultValue: '新建中转' })}
        okText={t('pages.inbounds.relay.create', { defaultValue: '创建中转' })}
        cancelText={t('close', { defaultValue: '关闭' })}
        confirmLoading={busy}
        width={640}
        onOk={create}
        onCancel={onClose}
        destroyOnHidden
      >
        <Alert
          type="info"
          message={t('pages.inbounds.relay.intro', {
            defaultValue: '用户连接「中转入口」，流量经本机转发到「落地出口」后出网。',
          })}
          style={{ marginBottom: 16 }}
        />

        <Divider titlePlacement="start" style={{ marginTop: 0 }}>
          {t('pages.inbounds.relay.entrySection', { defaultValue: '中转入口（用户连这台）' })}
        </Divider>
        <Form colon={false} labelCol={{ span: 6 }} wrapperCol={{ span: 18 }}>
          <Form.Item label={t('pages.inbounds.relay.entryProtocol', { defaultValue: '入口协议' })}>
            <Radio.Group
              value={entryPresetId}
              onChange={(e) => setEntryPresetId(e.target.value)}
              optionType="button"
              buttonStyle="solid"
              options={RELAY_ENTRY_PRESETS.map((p) => ({
                value: p.id,
                label: t(p.titleKey, { defaultValue: PRESET_FALLBACK[p.id].title }),
              }))}
            />
          </Form.Item>
          <Form.Item label={t('pages.inbounds.remark', { defaultValue: '备注' })}>
            <Input value={remark} onChange={(e) => setRemark(e.target.value)} placeholder={t('pages.inbounds.relay.defaultRemark', { defaultValue: '中转' })} />
          </Form.Item>
          <Form.Item label={t('pages.inbounds.relay.entryPort', { defaultValue: '入口端口' })}>
            <InputNumber min={1} max={65535} value={port} onChange={(v) => setPort(Number(v) || 0)} style={{ width: 160 }} />
          </Form.Item>
        </Form>

        <Divider titlePlacement="start">
          {t('pages.inbounds.relay.landingSection', { defaultValue: '落地出口（流量从这出网）' })}
        </Divider>
        <Form colon={false} labelCol={{ span: 6 }} wrapperCol={{ span: 18 }}>
          <Form.Item label={t('pages.inbounds.relay.landingProtocol', { defaultValue: '落地协议' })}>
            <Select
              value={landingProtocol}
              onChange={(v) => setLandingProtocol(v)}
              options={LANDING_PROTOCOLS}
              style={{ width: 220 }}
            />
          </Form.Item>

          {canLink && (
            <Form.Item label={t('pages.inbounds.relay.inputMode', { defaultValue: '填写方式' })}>
              <Radio.Group value={inputMode} onChange={(e) => setInputMode(e.target.value)}>
                <Radio value="link">{t('pages.inbounds.relay.pasteLink', { defaultValue: '粘贴分享链接' })}</Radio>
                <Radio value="manual">{t('pages.inbounds.relay.manual', { defaultValue: '手动填写' })}</Radio>
              </Radio.Group>
            </Form.Item>
          )}

          {effectiveMode === 'link' ? (
            <Form.Item label={t('pages.inbounds.relay.landingLink', { defaultValue: '落地链接' })}>
              <Input.TextArea
                value={link}
                onChange={(e) => setLink(e.target.value)}
                rows={3}
                placeholder="vless:// / vmess:// / trojan:// / ss://"
              />
            </Form.Item>
          ) : (
            <>
              <Form.Item
                label={t('pages.inbounds.relay.landingAddress', { defaultValue: '落地地址' })}
                extra={t('pages.inbounds.relay.landingAddressHint', { defaultValue: '可粘 socks5://用户:密码@IP:端口 或 host:port:用户:密码，自动拆分地址/端口/账号/密码和协议' })}
              >
                <Input
                  value={address}
                  onChange={(e) => onLandingAddressChange(e.target.value)}
                  placeholder="1.2.3.4  或  1.2.3.4:1080:user:pass"
                />
              </Form.Item>
              <Form.Item label={t('pages.inbounds.relay.landingPort', { defaultValue: '落地端口' })}>
                <InputNumber min={1} max={65535} value={landingPort} onChange={(v) => setLandingPort(Number(v) || 0)} style={{ width: 160 }} />
              </Form.Item>
              {(landingProtocol === 'vless' || landingProtocol === 'vmess') && (
                <Form.Item label="UUID">
                  <Input value={uuid} onChange={(e) => setUuid(e.target.value)} placeholder="客户端 UUID" />
                </Form.Item>
              )}
              {landingProtocol === 'trojan' && (
                <Form.Item label={t('pages.inbounds.relay.passwordLabel', { defaultValue: '密码' })}>
                  <Input value={password} onChange={(e) => setPassword(e.target.value)} />
                </Form.Item>
              )}
              {landingProtocol === 'shadowsocks' && (
                <>
                  <Form.Item label={t('pages.inbounds.relay.method', { defaultValue: '加密方式' })}>
                    <Select value={ssMethod} onChange={setSsMethod} options={SS_METHODS.map((m) => ({ value: m, label: m }))} style={{ width: 260 }} />
                  </Form.Item>
                  <Form.Item label={t('pages.inbounds.relay.passwordLabel', { defaultValue: '密码' })}>
                    <Input value={password} onChange={(e) => setPassword(e.target.value)} />
                  </Form.Item>
                </>
              )}
              {(landingProtocol === 'socks' || landingProtocol === 'http') && (
                <>
                  <Form.Item label={t('pages.inbounds.relay.usernameOptional', { defaultValue: '用户名（可选）' })}>
                    <Input value={user} onChange={(e) => setUser(e.target.value)} />
                  </Form.Item>
                  <Form.Item label={t('pages.inbounds.relay.passwordOptional', { defaultValue: '密码（可选）' })}>
                    <Input value={pass} onChange={(e) => setPass(e.target.value)} />
                  </Form.Item>
                </>
              )}
              <Typography.Paragraph type="secondary" style={{ fontSize: 12, marginInlineStart: '25%' }}>
                {t('pages.inbounds.relay.manualHint', {
                  defaultValue: '手动模式建立不带 TLS 的直连；落地是带 TLS/Reality 的节点时请改用「粘贴分享链接」。',
                })}
              </Typography.Paragraph>
            </>
          )}

          {landingFragile && (
            <Alert
              type="warning"
              showIcon
              style={{ marginBottom: 16 }}
              message={t('pages.inbounds.relay.fragileLandingHint', {
                defaultValue:
                  '这类落地如果是 xray/v2ray 实现，个别连接可能不稳；推荐用 VLESS / Trojan / SS-2022 / Hy2 / SOCKS5；入口已开嗅探，大多数情况能用。',
              })}
            />
          )}

          <Form.Item label={t('pages.inbounds.relay.testLanding', { defaultValue: '连通测试' })}>
            <Space wrap>
              <Button loading={testing} onClick={testLanding}>
                {t('pages.inbounds.relay.testLandingBtn', { defaultValue: '测试落地连通' })}
              </Button>
              {testResult?.ok && (
                <Typography.Text type="success">
                  {t('pages.nodes.connectionOk', { ms: testResult.delay, defaultValue: `连通正常 ({ms} ms)` })}
                </Typography.Text>
              )}
              {testResult && !testResult.ok && (
                <Typography.Text type="danger">
                  {t('pages.nodes.connectionFailed', { defaultValue: '连接失败' })}
                  {testResult.error ? `: ${testResult.error}` : ''}
                </Typography.Text>
              )}
            </Space>
          </Form.Item>
        </Form>
      </Modal>
    </>
  );
}

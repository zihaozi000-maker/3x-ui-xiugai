import { useEffect, useMemo, useState } from 'react';
import { useTranslation } from 'react-i18next';
import { Collapse, Modal, Segmented, Spin } from 'antd';
import { HttpUtil } from '@/utils';
import QrPanel from '@/pages/inbounds/QrPanel';
import type { ClientRecord } from '@/hooks/useClients';

interface SubSettings {
  enable: boolean;
  subURI: string;
  subJsonURI: string;
  subJsonEnable: boolean;
}

interface ClientQrModalProps {
  open: boolean;
  client: ClientRecord | null;
  subSettings?: SubSettings;
  onOpenChange: (open: boolean) => void;
}

interface ApiMsg<T = unknown> {
  success?: boolean;
  obj?: T;
}

const DEFAULT_SUB: SubSettings = { enable: false, subURI: '', subJsonURI: '', subJsonEnable: false };

export default function ClientQrModal({
  open,
  client,
  subSettings = DEFAULT_SUB,
  onOpenChange,
}: ClientQrModalProps) {
  const { t } = useTranslation();
  const [links, setLinks] = useState<string[]>([]);
  const [loading, setLoading] = useState(false);

  // 订阅地址两种模式:domain=走CF域名(需能访问CF);ip=直连服务器IP(没梯子也能拉)。
  const [subMode, setSubMode] = useState<'domain' | 'ip'>('domain');
  const [ipInfo, setIpInfo] = useState<{ publicIp: string; subPort: number; subPath: string }>({
    publicIp: '',
    subPort: 2096,
    subPath: '/sub/',
  });

  const subLink = useMemo(() => {
    if (!client?.subId || !subSettings?.enable || !subSettings?.subURI) return '';
    return subSettings.subURI + client.subId;
  }, [client?.subId, subSettings?.enable, subSettings?.subURI]);

  // IP 直连订阅:https://<公网IP>:<订阅端口><路径><订阅ID>
  const ipSubLink = useMemo(() => {
    if (!client?.subId || !ipInfo.publicIp) return '';
    const path = ipInfo.subPath.endsWith('/') ? ipInfo.subPath : ipInfo.subPath + '/';
    return `https://${ipInfo.publicIp}:${ipInfo.subPort}${path}${client.subId}`;
  }, [client?.subId, ipInfo]);

  const subJsonLink = useMemo(() => {
    if (!client?.subId || !subSettings?.enable) return '';
    if (!subSettings?.subJsonEnable || !subSettings?.subJsonURI) return '';
    return subSettings.subJsonURI + client.subId;
  }, [client?.subId, subSettings?.enable, subSettings?.subJsonEnable, subSettings?.subJsonURI]);

  const hasAnything =
    (subMode === 'domain' ? !!subLink : !!ipSubLink) || !!subJsonLink || links.length > 0;

  // 打开时拉取公网IP/订阅端口,用于生成 IP 直连订阅二维码。
  useEffect(() => {
    if (!open) return;
    let cancelled = false;
    (async () => {
      const msg = await HttpUtil.get('/panel/api/server/getDomainDefaults', undefined, {
        silent: true,
      });
      if (!cancelled && msg?.success && msg.obj) {
        const o = msg.obj as { publicIp?: string; subPort?: number; subPath?: string };
        setIpInfo({
          publicIp: (o.publicIp ?? '').trim(),
          subPort: o.subPort && o.subPort > 0 ? o.subPort : 2096,
          subPath: (o.subPath ?? '/sub/').trim() || '/sub/',
        });
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [open]);

  useEffect(() => {
    if (!open || !client?.subId) {
      setLinks([]);
      return;
    }
    let cancelled = false;
    setLoading(true);
    (async () => {
      try {
        const msg = await HttpUtil.get(
          `/panel/api/clients/subLinks/${encodeURIComponent(client.subId!)}`,
        ) as ApiMsg<string[]>;
        if (!cancelled) {
          setLinks(msg?.success && Array.isArray(msg.obj) ? msg.obj : []);
        }
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => { cancelled = true; };
  }, [open, client?.subId]);

  const [activeKey, setActiveKey] = useState<string[]>([]);

  const items = useMemo(() => {
    const out: { key: string; label: string; children: React.ReactNode }[] = [];
    // 按当前模式显示对应订阅二维码:域名订阅 或 IP直连订阅。
    if (subMode === 'domain' && subLink) {
      out.push({
        key: 'sub',
        label: t('subscription.title'),
        children: <QrPanel value={subLink} remark={`${client?.email || ''} — ${t('subscription.title')}`} />,
      });
    }
    if (subMode === 'ip' && ipSubLink) {
      out.push({
        key: 'subIp',
        label: 'IP 直连订阅',
        children: <QrPanel value={ipSubLink} remark={`${client?.email || ''} — IP订阅`} />,
      });
    }
    if (subJsonLink) {
      out.push({
        key: 'subJson',
        label: `${t('subscription.title')} (JSON)`,
        children: <QrPanel value={subJsonLink} remark={`${client?.email || ''} — JSON`} />,
      });
    }
    links.forEach((link, idx) => {
      out.push({
        key: `l${idx}`,
        label: `${t('pages.clients.link')} ${idx + 1}`,
        children: <QrPanel value={link} remark={`${client?.email || ''} #${idx + 1}`} />,
      });
    });
    return out;
  }, [subMode, subLink, ipSubLink, subJsonLink, links, client?.email, t]);

  useEffect(() => {
    if (!open) {
      setActiveKey([]);
      return;
    }
    setActiveKey(items.length > 0 ? [items[0].key] : []);
  }, [open, items]);

  return (
    <Modal
      open={open}
      title={client ? client.email : t('qrCode')}
      footer={null}
      width={520}
      centered
      onCancel={() => onOpenChange(false)}
    >
      <Spin spinning={loading}>
        {client?.subId && (
          <div style={{ marginBottom: 12 }}>
            <Segmented
              block
              value={subMode}
              onChange={(v) => setSubMode(v as 'domain' | 'ip')}
              options={[
                { label: '域名订阅(走CF)', value: 'domain' },
                { label: 'IP直连订阅(无梯子可用)', value: 'ip' },
              ]}
            />
            {subMode === 'ip' && !ipSubLink && (
              <div style={{ marginTop: 8, fontSize: 12, opacity: 0.6 }}>
                未能获取公网 IP,请稍后重试或手动用 IP 拼接订阅地址。
              </div>
            )}
          </div>
        )}
        {!client?.subId && !loading && (
          <div style={{ padding: 24, textAlign: 'center', opacity: 0.6 }}>{t('pages.clients.noSubId')}</div>
        )}
        {client?.subId && !hasAnything && !loading && (
          <div style={{ padding: 24, textAlign: 'center', opacity: 0.6 }}>{t('pages.clients.noLinks')}</div>
        )}
        {hasAnything && (
          <Collapse
            activeKey={activeKey}
            onChange={(keys) => setActiveKey(typeof keys === 'string' ? [keys] : (keys as string[]))}
            items={items}
          />
        )}
      </Spin>
    </Modal>
  );
}

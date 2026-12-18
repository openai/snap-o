import type { JSX } from "preact";
import { useEffect, useMemo, useState } from "preact/hooks";
import type { ToolContentClient } from "../../../network/client";
import { recordId, type RequestRecord } from "../../../network/cdp";
import { type BodyPreview, decodeGzipPreview, isGzipBody, makeBodyPayload } from "../../../network/payload";
import { isLikelyStreamingRequest } from "../../../network/request-classification";
import type { ToolUiState } from "../hooks/useToolUiState";
import { useAdaptiveTimingText } from "../hooks/useAdaptiveTimingText";
import { responseBodyCaptureMetadata, shouldRequestResponseBody } from "../lib/records";
import { BodySection, payloadMetadata } from "./PayloadView";
import { HeadersTable, Section } from "./Section";
import { FailureMessage, StatusBadge } from "./Status";
import { SseCopyAllButton, SseEventList, type SseStatus } from "./StreamEvents";
import { InterceptedResponses } from "./InterceptedResponses";
import { ResponseBodyContent } from "./ResponseBodyContent";

export function RequestDetail({
  client,
  record,
  uiState,
  isConnected = true,
  onRetryResponseBody,
  onRetryOriginalResponseBody
}: {
  client: ToolContentClient;
  record: RequestRecord;
  uiState: ToolUiState;
  isConnected?: boolean;
  onRetryResponseBody(): void;
  onRetryOriginalResponseBody?(): void;
}): JSX.Element {
  const requestPreview = useRequestPreview(record);
  const timingText = useAdaptiveTimingText(record.startedAt, record.endedAt, record.status);
  return useMemo(() => {
    const isSseResponse = isLikelyStreamingRequest(record);
    const streamStatus = sseStatus(record, isConnected);
    const streamClosedWithError =
      isSseResponse && record.streamClosed != null && record.streamClosed.reason !== "completed";
    const requestBody = makeBodyPayload({
      body: record.requestBody,
      preview: requestPreview,
      headers: record.requestHeaders,
      encoding: record.requestBodyEncoding
    });
    const responseBody = isSseResponse
      ? null
      : makeBodyPayload({
          body: record.responseBody,
          headers: record.responseHeaders,
          base64Encoded: record.responseBodyBase64Encoded,
          totalBytes: record.encodedDataLength
        });
    const isResponseBodyLoading = !isSseResponse && shouldRequestResponseBody(record);
    const responseBodyLoadError = !isSseResponse && responseBody == null ? record.responseBodyLoadError : null;
    const isOverwritten = record.interception?.outcome === "modified" || record.interception?.outcome === "mocked";
    const prefix = `request:${recordId(record)}`;
    const responseStream = isSseResponse ? (
      <Section
        title={
          <>
            Server-Sent Events
            <span className="section-status">· {streamStatus}</span>
          </>
        }
        storageKey={`${prefix}:stream`}
        uiState={uiState}
        trailing={<SseCopyAllButton client={client} events={record.streamEvents} />}
      >
        <SseEventList
          client={client}
          events={record.streamEvents}
          closed={record.streamClosed}
          status={streamStatus}
          storageKey={`${prefix}:stream`}
          uiState={uiState}
        />
      </Section>
    ) : null;

    return (
      <div className="detail-scroll">
        <header className="detail-header">
          <div className="title-row">
            <span className="detail-method">{record.method}</span>
            <h1>{record.url}</h1>
          </div>
          <div className="detail-meta">
            <StatusBadge record={record} />
            <span>{timingText}</span>
            {record.interception == null ? null : (
              <span
                className={`detail-interception ${record.interception.outcome === "unchanged" ? "watched" : "overwritten"}`}
              >
                {record.interception.outcome === "unchanged" ? "Watched" : "Overwritten"}
              </span>
            )}
          </div>
          {streamClosedWithError ? null : <FailureMessage status={record.status} />}
        </header>

        {record.requestHeaders.length === 0 ? null : (
          <Section
            title="Request Headers"
            storageKey={`${prefix}:requestHeaders`}
            uiState={uiState}
            initiallyExpanded={false}
          >
            <HeadersTable headers={record.requestHeaders} />
          </Section>
        )}
        {requestBody == null ? null : (
          <Section
            title="Request Body"
            meta={payloadMetadata(requestBody)}
            storageKey={`${prefix}:requestBody`}
            uiState={uiState}
            initiallyExpanded={false}
          >
            <BodySection
              client={client}
              payload={requestBody}
              storageKey={`${prefix}:requestBody:payload`}
              uiState={uiState}
            />
          </Section>
        )}
        {!isSseResponse && isConnected && record.status.kind === "pending" && !record.hasReceivedResponse ? (
          <div className="pending-response">Waiting for response</div>
        ) : null}
        {isOverwritten ? (
          <InterceptedResponses
            client={client}
            record={record}
            uiState={uiState}
            isConnected={isConnected}
            deliveredBody={responseBody}
            deliveredStream={responseStream}
            onRetryDeliveredBody={onRetryResponseBody}
            onRetryOriginalResponseBody={onRetryOriginalResponseBody}
          />
        ) : (
          <>
            {record.responseHeaders.length === 0 ? null : (
              <Section title="Response Headers" storageKey={`${prefix}:responseHeaders`} uiState={uiState}>
                <HeadersTable headers={record.responseHeaders} />
              </Section>
            )}
            {responseStream}
            {responseBody == null && !isResponseBodyLoading && responseBodyLoadError == null ? null : (
              <Section
                title="Response Body"
                meta={
                  responseBodyLoadError != null
                    ? null
                    : responseBody == null
                      ? responseBodyCaptureMetadata(record)
                      : payloadMetadata(responseBody)
                }
                storageKey={`${prefix}:responseBody`}
                uiState={uiState}
              >
                <ResponseBodyContent
                  client={client}
                  payload={responseBody}
                  loading={isResponseBodyLoading}
                  error={responseBodyLoadError}
                  isConnected={isConnected}
                  storageKey={`${prefix}:responseBody:payload`}
                  uiState={uiState}
                  onRetry={onRetryResponseBody}
                />
              </Section>
            )}
          </>
        )}
      </div>
    );
  }, [
    client,
    record,
    uiState,
    isConnected,
    onRetryResponseBody,
    onRetryOriginalResponseBody,
    requestPreview,
    timingText
  ]);
}

function sseStatus(record: RequestRecord, isConnected: boolean): SseStatus {
  if (record.streamClosed != null) return "Closed";
  if (!isConnected) return "Offline";
  if (record.hasReceivedResponse || record.streamEvents.length > 0) return "Streaming";
  return "Pending";
}

function useRequestPreview(record: RequestRecord): BodyPreview | null {
  const body = isGzipBody(record.requestHeaders, record.requestBodyEncoding) ? record.requestBody : null;
  const [decoded, setDecoded] = useState<{ body: string; preview: BodyPreview } | null>(null);

  useEffect(() => {
    if (body == null) {
      setDecoded(null);
      return;
    }
    const controller = new AbortController();
    void decodeGzipPreview(body, controller.signal).then((preview) => {
      if (!controller.signal.aborted) setDecoded(preview ? { body, preview } : null);
    });
    return () => controller.abort();
  }, [body]);

  return decoded && decoded.body === body ? decoded.preview : null;
}
